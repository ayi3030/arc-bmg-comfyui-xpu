# 本地安装脚本：把本仓库 CI 产出的 wheel / zip 装进现役 ComfyUI。
#
# 设计原则（照经验，不做"文档里写几行命令"那种）：
#   - 先全部前置校验，任一不过就停，绝不半途改环境
#   - 装前把现状落到备份目录（pip freeze + custom_nodes 清单）
#   - 装后逐项复核版本与锚
#   - 支持 -DryRun 只校验不动手
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts\install-local.ps1 `
#       -ComfyRoot "E:\AIwork\ComfyUI_windows_portable" -DistDir "E:\AIwork\_xpu_build_env\dist"
#
#   powershell -ExecutionPolicy Bypass -File scripts\install-local.ps1 -ComfyRoot ... -DistDir ... -DryRun

param(
    [string]$ComfyRoot = "",
    [string]$DistDir = "",
    [string]$BackupRoot = "",
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# ----------------------------------------------------------------------------
# 0. 定位 ComfyUI 与 python
# ----------------------------------------------------------------------------
if (-not $ComfyRoot) {
    foreach ($c in @('E:\AIwork\ComfyUI_windows_portable', 'D:\AIwork\ComfyUI_windows_portable', 'C:\ComfyUI_windows_portable')) {
        if (Test-Path $c) { $ComfyRoot = $c; break }
    }
}
if (-not $ComfyRoot -or -not (Test-Path $ComfyRoot)) {
    throw "[FAIL] 找不到 ComfyUI 目录，请用 -ComfyRoot 指定"
}
$ComfyRoot = (Resolve-Path $ComfyRoot).Path

$py = Join-Path $ComfyRoot 'python_embeded\python.exe'
if (-not (Test-Path $py)) { throw "[FAIL] 找不到 $py（portable 版布局）" }

$customNodes = Join-Path $ComfyRoot 'ComfyUI\custom_nodes'
if (-not (Test-Path $customNodes)) {
    $customNodes = Join-Path $ComfyRoot 'custom_nodes'
}
if (-not (Test-Path $customNodes)) { throw "[FAIL] 找不到 custom_nodes 目录" }

if (-not $DistDir) { $DistDir = Join-Path $ComfyRoot '..\_dist' }
if (-not (Test-Path $DistDir)) { throw "[FAIL] 找不到产物目录 $DistDir，请用 -DistDir 指定" }
$DistDir = (Resolve-Path $DistDir).Path

if (-not $BackupRoot) { $BackupRoot = Join-Path $ComfyRoot '_backup' }

Write-Host "ComfyUI : $ComfyRoot"
Write-Host "python  : $py"
Write-Host "nodes   : $customNodes"
Write-Host "dist    : $DistDir"
Write-Host "backup  : $BackupRoot"
Write-Host ""

# ----------------------------------------------------------------------------
# 1. 前置校验：解释器与 torch
# ----------------------------------------------------------------------------
Write-Host '=== [1/5] 解释器与 torch ==='
& $py -c "import sys;print('python',sys.version.split()[0]);assert sys.version_info[:2]==(3,13),'need py3.13'"
if ($LASTEXITCODE -ne 0) { throw "[FAIL] python 不是 3.13" }
& $py -c "import torch;print('torch',torch.__version__);assert torch.__version__=='2.16.0+xpu',torch.__version__"
if ($LASTEXITCODE -ne 0) { throw "[FAIL] torch 不是 2.16.0+xpu，先升级 torch 再跑本脚本" }

# ----------------------------------------------------------------------------
# 2. 前置校验：产物齐不齐
# ----------------------------------------------------------------------------
Write-Host ''
Write-Host '=== [2/5] 产物清单 ==='
$needWheels = @(
    @{ pattern = 'omni_xpu_kernel-*.whl';              label = 'kernel' },
    @{ pattern = 'comfy_kitchen-0.2.45-*.whl';         label = 'comfy-kitchen 0.2.45' },
    @{ pattern = 'comfy_kitchen_xpu_runtime-0.2.45-*.whl'; label = 'kitchen provider 0.2.45' },
    @{ pattern = 'comfy_aimdo-0.6.2-*.whl';            label = 'comfy-aimdo 0.6.2' },
    @{ pattern = 'comfy_aimdo_xpu_runtime-0.6.2-*.whl';label = 'aimdo provider 0.6.2' }
)
$resolved = @{}
foreach ($n in $needWheels) {
    $f = Get-ChildItem -Path $DistDir -Filter $n.pattern -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $f) { throw "[FAIL] 缺 wheel：$($n.pattern)（$($n.label)）" }
    $resolved[$n.label] = $f.FullName
    Write-Host ("  [ok] {0,-26} {1}" -f $n.label, $f.Name)
}

$needZips = @(
    @{ pattern = 'ComfyUI-OmniXPU-*.zip';      dir = 'ComfyUI-OmniXPU' },
    @{ pattern = 'ComfyUI-GGUF-XPU-*.zip';     dir = 'ComfyUI-GGUF-XPU' },
    @{ pattern = 'ComfyUI-nunchaku-XPU-*.zip'; dir = 'ComfyUI-nunchaku-XPU' },
    @{ pattern = 'comfy-mono-decode-xpu-*.zip';dir = 'comfy-mono-decode-xpu' }
)
foreach ($n in $needZips) {
    $f = Get-ChildItem -Path $DistDir -Filter $n.pattern -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $f) { throw "[FAIL] 缺节点包：$($n.pattern)" }
    Write-Host ("  [ok] {0,-26} {1}" -f $n.dir, $f.Name)
    $resolved["zip:$($n.dir)"] = $f.FullName
}

# 旧 SolAttn 残留会抢注册 attention 函数，必须先清掉
$stale = Get-ChildItem -Path $customNodes -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like '*SolAttn*' }
if ($stale) {
    Write-Warning "发现旧 SolAttn 插件，会抢注册同名 attention 函数，必须移出 custom_nodes："
    $stale | ForEach-Object { Write-Warning "  $($_.FullName)" }
    if (-not $DryRun) { throw "[FAIL] 请先移走旧 SolAttn 插件再跑" }
}

if ($DryRun) {
    Write-Host ''
    Write-Host '=== DryRun：前置校验全部通过，未改动任何文件 ==='
    return
}

# ----------------------------------------------------------------------------
# 3. 备份现状
# ----------------------------------------------------------------------------
Write-Host ''
Write-Host '=== [3/5] 备份现状 ==='
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bak = Join-Path $BackupRoot "install-$stamp"
New-Item -ItemType Directory -Force -Path $bak | Out-Null
& $py -m pip freeze | Out-File -FilePath (Join-Path $bak 'pip-freeze.txt') -Encoding utf8
Get-ChildItem $customNodes -Directory | Select-Object -ExpandProperty Name |
    Out-File -FilePath (Join-Path $bak 'custom-nodes-before.txt') -Encoding utf8
Write-Host "  备份落点：$bak"

# ----------------------------------------------------------------------------
# 4. 安装
# ----------------------------------------------------------------------------
Write-Host ''
Write-Host '=== [4/5] 安装 wheel ==='
Write-Host '  -- kernel（--no-deps --force-reinstall）'
& $py -m pip install --no-deps --force-reinstall $resolved['kernel']
if ($LASTEXITCODE -ne 0) { throw '[FAIL] kernel 安装失败' }

Write-Host '  -- comfy-kitchen 0.2.45 + kitchen provider'
& $py -m pip install --no-deps --force-reinstall $resolved['comfy-kitchen 0.2.45'] $resolved['kitchen provider 0.2.45']
if ($LASTEXITCODE -ne 0) { throw '[FAIL] kitchen 安装失败' }

Write-Host '  -- comfy-aimdo 0.6.2 + aimdo provider'
& $py -m pip install --no-deps --force-reinstall $resolved['comfy-aimdo 0.6.2'] $resolved['aimdo provider 0.6.2']
if ($LASTEXITCODE -ne 0) { throw '[FAIL] aimdo 安装失败' }

Write-Host ''
Write-Host '=== 解压 custom_nodes ==='
foreach ($n in $needZips) {
    $target = Join-Path $customNodes $n.dir
    if (Test-Path $target) {
        Write-Host "  [skip] 已存在 $($n.dir)（如需覆盖请先手动移走）"
        continue
    }
    Expand-Archive -LiteralPath $resolved["zip:$($n.dir)"] -DestinationPath $customNodes -Force
    if (-not (Test-Path (Join-Path $target '__init__.py'))) {
        throw "[FAIL] $($n.dir) 解压后缺 __init__.py"
    }
    Write-Host "  [ok] $($n.dir)"
}

# ----------------------------------------------------------------------------
# 5. 装后复核
# ----------------------------------------------------------------------------
Write-Host ''
Write-Host '=== [5/5] 复核 ==='
& $py -c @"
import importlib.metadata as md
for name in ('omni-xpu-kernel','comfy-kitchen','comfy-kitchen-xpu-runtime','comfy-aimdo','comfy-aimdo-xpu-runtime'):
    try:
        print(f'  {name:28} {md.version(name)}')
    except md.PackageNotFoundError:
        print(f'  {name:28} MISSING')
"@
if ($LASTEXITCODE -ne 0) { throw '[FAIL] 复核失败' }

& $py -c "import omnixpu" 2>$null
Get-ChildItem (Join-Path $customNodes 'ComfyUI-OmniXPU') -Filter 'provider.json' -Recurse -ErrorAction SilentlyContinue |
    ForEach-Object { Write-Host "  provider manifest: $($_.FullName)" }

Write-Host ''
Write-Host '=== 完成 ==='
Write-Host '启动前确认 bat 里有：'
Write-Host '  set OMNI_ATTN_BACKEND=cute'
Write-Host '  set OMNI_XPU_NA3D_SKU=bmg'
Write-Host '  --enable-dynamic-vram'
Write-Host "回退用备份：$bak"
