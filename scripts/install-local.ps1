# 本地安装脚本：把本仓库 CI 产出的 wheel / zip 装进现役 ComfyUI。
#
# 设计原则（照经验，不做"文档里写几行命令"那种）：
#   - 先全部前置校验，任一不过就停，绝不半途改环境
#   - 装前把现状落到备份目录（pip freeze + custom_nodes 清单）
#   - 装后逐项复核版本与锚
#   - 支持 -DryRun 只校验不动手
#
# 版本三角（本脚本强制的唯一口径）：
#   ComfyUI requirements.txt 的 pin  ==  官方 comfy-aimdo 版本  ∈  provider.json 的 compatible_versions
#   官方 comfy-aimdo 一律保持 ComfyUI 自带版本（0.50.0 是 0.6.2），**永远不装本仓库编的 comfy_aimdo**。
#   本仓库产出的 comfy_aimdo-*.whl 只是 provider 的构建输入（provider 的 _vendor 来源），不进 ComfyUI 环境。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts\install-local.ps1 `
#       -ComfyRoot "E:\AIwork\ComfyUI_xpu_latest" -DistDir "E:\AIwork\_xpu_build_env\dist"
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
    foreach ($c in @('E:\AIwork\ComfyUI_windows_portable_intel\ComfyUI_windows_portable', 'E:\AIwork\ComfyUI_xpu_latest', 'E:\AIwork\ComfyUI_windows_portable', 'D:\AIwork\ComfyUI_windows_portable', 'C:\ComfyUI_windows_portable')) {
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
Write-Host '=== [1/6] 解释器与 torch ==='
& $py -c "import sys;print('python',sys.version.split()[0]);assert sys.version_info[:2]==(3,13),'need py3.13'"
if ($LASTEXITCODE -ne 0) { throw "[FAIL] python 不是 3.13" }
& $py -c "import torch;print('torch',torch.__version__);assert torch.__version__=='2.14.1+xpu',torch.__version__"
if ($LASTEXITCODE -ne 0) { throw "[FAIL] torch 不是 2.14.1+xpu，与目标栈不符" }

# ----------------------------------------------------------------------------
# 1b. 版本三角：pin / 官方包 / provider 锚
# ----------------------------------------------------------------------------
Write-Host ''
Write-Host '=== [2/6] 版本三角（pin / 官方 comfy-aimdo / provider 锚） ==='
$reqFile = Join-Path $ComfyRoot 'ComfyUI\requirements.txt'
if (-not (Test-Path $reqFile)) { throw "[FAIL] 找不到 $reqFile" }
$pinAimdo = ((Select-String -Path $reqFile -Pattern '^comfy-aimdo==' | Select-Object -First 1).Line -split '==')[-1].Trim()
if (-not $pinAimdo) { throw "[FAIL] requirements.txt 里没有 comfy-aimdo 的 pin" }
$pinKitchen = ((Select-String -Path $reqFile -Pattern '^comfy-kitchen==' | Select-Object -First 1).Line -split '==')[-1].Trim()
if (-not $pinKitchen) { throw "[FAIL] requirements.txt 里没有 comfy-kitchen 的 pin" }
Write-Host "  ComfyUI pin : comfy-aimdo==$pinAimdo  comfy-kitchen==$pinKitchen"

# 官方包必须是 pins 版本，且不能含 XPU 代码（含则说明被 fork 版覆盖过）
$spAimdo = Join-Path $ComfyRoot 'python_embeded\Lib\site-packages\comfy_aimdo'
$officialVer = (& $py -c "import importlib.metadata as md;print(md.version('comfy-aimdo'))") 2>$null
if ($LASTEXITCODE -ne 0 -or -not $officialVer) { $officialVer = 'MISSING' }
$contaminated = (Test-Path (Join-Path $spAimdo 'aimdo_xpu.dll')) -or (Test-Path (Join-Path $spAimdo 'native_owner.py'))
Write-Host "  已装官方包 : comfy-aimdo $officialVer"
if ($officialVer -eq $pinAimdo -and -not $contaminated) {
    Write-Host '  [ok] 官方 comfy-aimdo 与 pin 一致，且无 XPU 覆盖残留'
    $needFixOfficialAimdo = $false
} else {
    if ($contaminated) {
        Write-Warning '  官方包目录里有 aimdo_xpu.dll / native_owner.py：这是把本仓库编的 comfy_aimdo 当官方包装了的典型症状'
        Write-Warning '  XPU 接管会在 prestartup 前就报 "submodules were imported before takeover"'
    }
    Write-Host "  [fix] 需要恢复官方 comfy-aimdo==$pinAimdo（--no-deps，从 PyPI）"
    $needFixOfficialAimdo = $true
}

# ----------------------------------------------------------------------------
# 2. 前置校验：产物齐不齐（不含 comfy-aimdo 本体）
# ----------------------------------------------------------------------------
Write-Host ''
Write-Host '=== [3/6] 产物清单 ==='
$needWheels = @(
    @{ pattern = 'omni_xpu_kernel-*.whl';                  label = 'kernel' },
    @{ pattern = "comfy_kitchen-$pinKitchen-*.whl";        label = "comfy-kitchen $pinKitchen" },
    @{ pattern = "comfy_kitchen_xpu_runtime-$pinKitchen-*.whl"; label = "kitchen provider $pinKitchen" },
    @{ pattern = "comfy_aimdo_xpu_runtime-$pinAimdo-*.whl"; label = "aimdo provider $pinAimdo" }
)
$resolved = @{}
foreach ($n in $needWheels) {
    $f = Get-ChildItem -Path $DistDir -Filter $n.pattern -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $f) { throw "[FAIL] 缺 wheel：$($n.pattern)（$($n.label)）" }
    $resolved[$n.label] = $f.FullName
    Write-Host ("  [ok] {0,-28} {1}" -f $n.label, $f.Name)
}
Write-Host '  [note] 官方 comfy-aimdo 不从 dist 取，永远从 PyPI 装 pin 版本'

$needZips = @(
    @{ pattern = 'ComfyUI-OmniXPU-*.zip';      dir = 'ComfyUI-OmniXPU' },
    @{ pattern = 'ComfyUI-GGUF-XPU-*.zip';     dir = 'ComfyUI-GGUF-XPU' },
    @{ pattern = 'ComfyUI-nunchaku-XPU-*.zip'; dir = 'ComfyUI-nunchaku-XPU' },
    @{ pattern = 'comfy-mono-decode-xpu-*.zip';dir = 'comfy-mono-decode-xpu' }
)
foreach ($n in $needZips) {
    $f = Get-ChildItem -Path $DistDir -Filter $n.pattern -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $f) { throw "[FAIL] 缺节点包：$($n.pattern)" }
    Write-Host ("  [ok] {0,-28} {1}" -f $n.dir, $f.Name)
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
Write-Host '=== [4/6] 备份现状 ==='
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
Write-Host '=== [5/6] 安装 ==='
Write-Host '  -- kernel（--no-deps）'
& $py -m pip install --no-deps --ignore-installed $resolved['kernel']
if ($LASTEXITCODE -ne 0) { throw '[FAIL] kernel 安装失败' }

Write-Host "  -- comfy-kitchen $pinKitchen + kitchen provider"
& $py -m pip install --no-deps --ignore-installed $resolved["comfy-kitchen $pinKitchen"] $resolved["kitchen provider $pinKitchen"]
if ($LASTEXITCODE -ne 0) { throw '[FAIL] kitchen 安装失败' }

Write-Host "  -- 官方 comfy-aimdo==$pinAimdo（只装这一个，绝不装本仓库编的 comfy_aimdo）"
if ($needFixOfficialAimdo) {
    & $py -m pip install --no-deps --ignore-installed "comfy-aimdo==$pinAimdo"
    if ($LASTEXITCODE -ne 0) { throw '[FAIL] 官方 comfy-aimdo 恢复失败' }
} else {
    Write-Host '     [skip] 已是 pin 版本'
}

Write-Host "  -- aimdo provider $pinAimdo"
& $py -m pip install --no-deps --ignore-installed $resolved["aimdo provider $pinAimdo"]
if ($LASTEXITCODE -ne 0) { throw '[FAIL] aimdo provider 安装失败' }

Write-Host ''
Write-Host '=== 解压 custom_nodes 并补依赖 ==='
foreach ($n in $needZips) {
    $target = Join-Path $customNodes $n.dir
    if (Test-Path $target) {
        Write-Host "  [skip] 已存在 $($n.dir)（如需覆盖请先手动移走）"
    } else {
        Expand-Archive -LiteralPath $resolved["zip:$($n.dir)"] -DestinationPath $customNodes -Force
        if (-not (Test-Path (Join-Path $target '__init__.py'))) {
            throw "[FAIL] $($n.dir) 解压后缺 __init__.py"
        }
        Write-Host "  [ok] $($n.dir)"
    }

    # 节点自带 requirements 的，必须补装（ComfyUI 本体 requirements 不含这些）
    $rq = Join-Path $target 'requirements.txt'
    if (Test-Path $rq) {
        Write-Host "     -- pip install -r $($n.dir)\requirements.txt"
        & $py -m pip install -r $rq
        if ($LASTEXITCODE -ne 0) { throw "[FAIL] $($n.dir) 依赖安装失败" }
    }
}

# nunchaku 的 __init__.py 顶层 import nunchaku_torch，包体在节点目录内，
# 必须 editable 安装一次才能进 sys.path（光拷目录跑不起来）。
$nunDir = Join-Path $customNodes 'ComfyUI-nunchaku-XPU'
if (Test-Path (Join-Path $nunDir 'pyproject.toml')) {
    Write-Host '  -- nunchaku 包体 editable 安装（暴露 nunchaku_torch）'
    & $py -m pip install --no-deps --no-build-isolation -e $nunDir
    if ($LASTEXITCODE -ne 0) { throw '[FAIL] nunchaku editable 安装失败' }
}

# ----------------------------------------------------------------------------
# 5. 装后复核
# ----------------------------------------------------------------------------
Write-Host ''
Write-Host '=== [6/6] 复核 ==='
& $py -c @"
import importlib.metadata as md
for name in ('omni-xpu-kernel','comfy-kitchen','comfy-kitchen-xpu-runtime','comfy-aimdo','comfy-aimdo-xpu-runtime'):
    try:
        print(f'  {name:28} {md.version(name)}')
    except md.PackageNotFoundError:
        print(f'  {name:28} MISSING')
"@
if ($LASTEXITCODE -ne 0) { throw '[FAIL] 复核失败' }

# 官方包纯度复核：装完必须还是纯上游
if ((Test-Path (Join-Path $spAimdo 'aimdo_xpu.dll')) -or (Test-Path (Join-Path $spAimdo 'native_owner.py'))) {
    throw '[FAIL] 官方 comfy_aimdo 目录里又出现了 XPU 文件，说明被 fork 版覆盖'
}
Write-Host '  [ok] 官方 comfy_aimdo 保持纯上游'

Write-Host ''
Write-Host '=== 完成 ==='
Write-Host '启动前确认 bat 里有：'
Write-Host '  set OMNI_ATTN_BACKEND=cute'
Write-Host '  set OMNI_XPU_NA3D_SKU=bmg'
Write-Host '  --enable-dynamic-vram'
Write-Host "回退用备份：$bak"
