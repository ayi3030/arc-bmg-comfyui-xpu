# comfy-kitchen 的版本号口径改动（只改一处）
#   目标：源 wheel 的 METADATA Version 精确等于 0.2.45，provider 的锚
#   compatible_versions 才会是 ["0.2.45"]，与 ComfyUI 0.50.0 的
#   comfy-kitchen==0.2.45 匹配。
#
# 版本号是对齐口径、不是实现版本：本仓库 pin 的 f0c819d 实现树不动，
# 只把 pyproject 的 version 声明抬到 0.2.45。这与上游指南的说明一致
# （"版本号是「对齐口径」，不是实现版本"）。
param(
    [string]$KitchenRoot = "D:\b\comfy-kitchen-xpu"
)

$ErrorActionPreference = 'Stop'
$pyproject = Join-Path $KitchenRoot 'pyproject.toml'
if (-not (Test-Path -LiteralPath $pyproject)) { throw "[FAIL] pyproject.toml not found: $pyproject" }

function Write-TextNoBom {
    param([string]$Path, [string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

$old = 'version = "0.2.41"'
$new = 'version = "0.2.45"'

$text = [System.IO.File]::ReadAllText($pyproject)
if ($text.Contains($new)) {
    Write-Host "  [skip] pyproject version 已是 $new"
} else {
    $hits = ([regex]::Matches($text, [regex]::Escape($old))).Count
    if ($hits -ne 1) { throw "[FAIL] '$old' 出现 $hits 次（期望 1 次）" }
    Write-TextNoBom -Path $pyproject -Text $text.Replace($old, $new)
    Write-Host "  [ok]   pyproject version -> 0.2.45"
}

$after = [System.IO.File]::ReadAllText($pyproject)
if (-not $after.Contains($new)) { throw '[FAIL] version 改动未生效' }
Write-Host '=== kitchen locks done ==='
