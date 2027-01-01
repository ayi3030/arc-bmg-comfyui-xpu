@echo off
rem ============================================================================
rem omni_xpu_kernel Windows BMG wheel build
rem 照抄 upstream omni/omni_xpu_kernel/WHL_BUILD_INSTALL.md 第 6 节
rem
rem 本栈对齐 ComfyUI 0.50.0 便携版原装环境：torch 2.14.1+xpu + oneAPI 2026.1.0。
rem   1) torch 2.14.1+xpu（官方 XPU 索引；上游 pin 原生支持 2.14）
rem   2) oneDNN 为官方 build.sh 的 pin（03c022d3 / 2026.0.0）
rem   3) 唯一编译参数改动由 scripts/apply-locks.ps1 在 build 前落地（CUTE 诊断抑制）
rem 其余（单 shell、OMNI_XPU_DEVICE=bmg、OMNI_XPU_REQUIRE_CUTE=1、PATH/INCLUDE/LIB
rem 顺序、conda oneAPI 前缀）与历史跑通配方一字不改。
rem ============================================================================
setlocal

if "%BUILD_ROOT%"=="" set "BUILD_ROOT=D:\b"
set "ONEAPI_ROOT=C:\oneapi"
set "ONEAPI_BIN=%ONEAPI_ROOT%\Library\bin"
set "ONEAPI_INC=%ONEAPI_ROOT%\Library\include"
set "ONEAPI_LIB=%ONEAPI_ROOT%\Library\lib"
set "OCLOC_DIR=%ONEAPI_ROOT%\bin"
set "DNNLROOT=%BUILD_ROOT%\onednn-install"
set "CUTLASS_SYCL_ROOT=%BUILD_ROOT%\sycl-tla"
set "PY=%BUILD_ROOT%\venv\Scripts\python.exe"
set "VENV=%BUILD_ROOT%\venv"
set "ONEDNN_COMMIT=03c022d3ffdcee958cfacbe720048e725fdf644c"

rem ---- MSVC ----
call "C:\Program Files\Microsoft Visual Studio\18\Enterprise\Common7\Tools\VsDevCmd.bat" -arch=amd64 -host_arch=amd64
if errorlevel 1 (echo [FAIL] VsDevCmd & exit /b 10)

rem ---- 编译工具链存在性自证（缺一个就打印真实目录并退出，不做兜底）----
for %%P in (
  "%ONEAPI_BIN%\icx.exe"
  "%ONEAPI_BIN%\compiler\sycl-post-link.exe"
  "%ONEAPI_BIN%\compiler\llvm-foreach.exe"
  "%ONEAPI_BIN%\compiler\llvm-link.exe"
  "%OCLOC_DIR%\ocloc.exe"
) do (
  if not exist %%P (
    echo [FAIL] missing %%P
    echo --- C:\oneapi\Library\bin ---
    dir /b "%ONEAPI_BIN%" 2>nul
    echo --- C:\oneapi\Library\bin\compiler ---
    dir /b "%ONEAPI_BIN%\compiler" 2>nul
    echo --- C:\oneapi\bin ---
    dir /b "%OCLOC_DIR%" 2>nul
    exit /b 11
  )
)
if not exist "%ONEAPI_INC%\sycl" (
  echo [FAIL] missing %ONEAPI_INC%\sycl
  dir /b "%ONEAPI_INC%" 2>nul
  exit /b 12
)

rem ---- PATH / INCLUDE / LIB 顺序：compiler bin -> compiler bin\compiler -> ocloc
rem      之后 venv\Library\bin（torch 自带 sycl9/编译器运行时）-> torch\lib -> DNNLROOT\bin ----
set "PATH=%ONEAPI_BIN%;%ONEAPI_BIN%\compiler;%OCLOC_DIR%;%VENV%\Library\bin;%VENV%\Lib\site-packages\torch\lib;%DNNLROOT%\bin;%PATH%"
set "INCLUDE=%ONEAPI_INC%;%ONEAPI_INC%\sycl;%INCLUDE%"
set "LIB=%ONEAPI_LIB%;%VENV%\Lib\site-packages\torch\lib;%LIB%"
set "OMNI_XPU_DEVICE=bmg"
set "OMNI_XPU_REQUIRE_CUTE=1"
set "MAX_JOBS=8"
set "OMNI_ATTN_BACKEND=cute"
set "ONEDNN_INCLUDE=%DNNLROOT%\include"
set "ONEDNN_LIB=%DNNLROOT%\lib"
set "ONEDNN_RUNTIME=%DNNLROOT%\bin\dnnl.dll"

echo === where ===
where cl
where icx
where llvm-foreach
where sycl-post-link
where ocloc
echo === torch ===
"%PY%" -c "import torch,sys;print('python',sys.executable);print('torch',torch.__version__,torch.version.xpu);assert torch.__version__=='2.14.1+xpu'"
if errorlevel 1 exit /b 13
echo === venv\Library\bin sycl ===
dir /b "%VENV%\Library\bin\sycl*.dll" 2>nul

rem ---- oneDNN：官方 pin commit，同一 shell 内配置+编译+安装 ----
if exist "%DNNLROOT%\lib\dnnl.lib" if exist "%DNNLROOT%\bin\dnnl.dll" goto :onednn_ready
echo === build oneDNN @ %ONEDNN_COMMIT% (SYCL GPU, SHARED) ===
if not exist "%BUILD_ROOT%\onednn-src\.git" (
  git clone --filter=blob:none --no-checkout https://github.com/uxlfoundation/oneDNN.git "%BUILD_ROOT%\onednn-src"
  if errorlevel 1 exit /b 20
)
git -C "%BUILD_ROOT%\onednn-src" fetch --depth 1 origin %ONEDNN_COMMIT%
if errorlevel 1 exit /b 21
git -C "%BUILD_ROOT%\onednn-src" checkout --detach %ONEDNN_COMMIT%
if errorlevel 1 exit /b 22
git -C "%BUILD_ROOT%\onednn-src" rev-parse HEAD
cmake -S "%BUILD_ROOT%\onednn-src" -B "%BUILD_ROOT%\onednn-build" -G Ninja ^
  -DCMAKE_BUILD_TYPE=Release "-DCMAKE_INSTALL_PREFIX=%DNNLROOT%" ^
  -DCMAKE_C_COMPILER=icx -DCMAKE_CXX_COMPILER=icx ^
  -DDNNL_LIBRARY_TYPE=SHARED ^
  -DDNNL_CPU_RUNTIME=NONE -DDNNL_GPU_RUNTIME=SYCL -DDNNL_GPU_VENDOR=INTEL ^
  -DDNNL_BUILD_DOC=OFF -DDNNL_BUILD_EXAMPLES=OFF -DDNNL_BUILD_TESTS=OFF ^
  -DONEDNN_BUILD_GRAPH=OFF
if errorlevel 1 exit /b 23
cmake --build "%BUILD_ROOT%\onednn-build" --parallel 8
if errorlevel 1 exit /b 24
cmake --install "%BUILD_ROOT%\onednn-build"
if errorlevel 1 exit /b 25
:onednn_ready
echo === oneDNN 自证 ===
dir /b "%DNNLROOT%\include\oneapi\dnnl\dnnl.hpp" 2>nul || (echo [FAIL] dnnl.hpp missing & exit /b 26)
dir /b "%DNNLROOT%\lib\dnnl.lib" 2>nul || (echo [FAIL] dnnl.lib missing & exit /b 27)
dir /b "%DNNLROOT%\bin\dnnl.dll" 2>nul || (echo [FAIL] dnnl.dll missing & exit /b 28)

rem ---- kernel wheel：同一个 shell、no-build-isolation ----
echo === pip wheel omni_xpu_kernel ===
cd /d "%BUILD_ROOT%\llm-scaler\omni\omni_xpu_kernel"
if errorlevel 1 exit /b 30
"%PY%" -m pip wheel . --wheel-dir "%BUILD_ROOT%\wheels" --no-build-isolation --no-deps
if errorlevel 1 exit /b 31
echo === wheels ===
dir /b "%BUILD_ROOT%\wheels"
endlocal
exit /b 0
