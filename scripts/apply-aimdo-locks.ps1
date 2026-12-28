# comfy-aimdo 的版本号口径改动（只改一处）
#   目标：源 wheel 的 METADATA Version 精确等于 0.6.2，这样
#   packaging/xpu_runtime_provider/build_wheel.py 生成的 provider 锚
#   compatible_versions 正好是 ["0.6.2"]，与 ComfyUI 0.50.0 的
#   comfy-aimdo==0.6.2 匹配。
#
# 上游 _port_build 无条件追加 "+xpu[.g<sha>]"，在干净 tag / 真实 CI 上会得到
# 0.6.2+xpu 这样的 local 段，锚就不等于 0.6.2 了。这里只让"无 commit、无
# dirty"的情形返回空串；带 commit 或 dirty 时行为与上游完全一致。
param(
    [string]$AimdoRoot = "D:\b\comfy-aimdo-xpu"
)

$ErrorActionPreference = 'Stop'
$setupFile = Join-Path $AimdoRoot 'setup.py'
if (-not (Test-Path -LiteralPath $setupFile)) { throw "[FAIL] setup.py not found: $setupFile" }

function Write-TextNoBom {
    param([string]$Path, [string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

$old = @'
def _port_build(version):
    """Identify the port and the exact commit that built the artifact."""
    parts = ["xpu"]
'@

$new = @'
def _port_build(version):
    """Identify the port and the exact commit that built the artifact."""
    if not version.node and not version.dirty:
        return ""
    parts = ["xpu"]
'@

$text = [System.IO.File]::ReadAllText($setupFile)
if ($text.Contains('if not version.node and not version.dirty:')) {
    Write-Host '  [skip] _port_build 已是目标形态'
} else {
    $hits = ([regex]::Matches($text, [regex]::Escape($old))).Count
    if ($hits -ne 1) { throw "[FAIL] _port_build 原文出现 $hits 次（期望 1 次）" }
    Write-TextNoBom -Path $setupFile -Text $text.Replace($old, $new)
    Write-Host '  [ok]   _port_build 干净构建不再追加 local 段'
}

$after = [System.IO.File]::ReadAllText($setupFile)
if (-not $after.Contains('if not version.node and not version.dirty:')) {
    throw '[FAIL] _port_build 改动未生效'
}
Write-Host '=== aimdo locks done ==='
