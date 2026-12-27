# 版本锁类声明改动（只改这两处，其它一律不动）
#   1) omni_xpu_kernel/_version.py  __supported_torch_minors__ 追加 "2.15","2.16"
#   2) setup.py                     get_torch_cxx_standard 由 == "2.14" 改为 >= (2,14)
# 原则：精确匹配、出现次数必须为 1、幂等；匹配不上就失败退出，不做模糊替换。
param(
    [string]$KernelRoot = "D:\b\llm-scaler\omni\omni_xpu_kernel"
)

$ErrorActionPreference = 'Stop'

$versionFile = Join-Path $KernelRoot 'omni_xpu_kernel\_version.py'
$setupFile   = Join-Path $KernelRoot 'setup.py'

foreach ($f in @($versionFile, $setupFile)) {
    if (-not (Test-Path -LiteralPath $f)) { throw "[FAIL] 源文件不存在：$f" }
}

function Write-TextNoBom {
    param([string]$Path, [string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Replace-Exact {
    param(
        [string]$Path,
        [string]$Old,
        [string]$New,
        [string]$Label,
        [string]$DoneProbe
    )
    $text = [System.IO.File]::ReadAllText($Path)
    if ($text.Contains($DoneProbe)) {
        Write-Host "  [skip] $Label 已是目标形态"
        return
    }
    $hits = ([regex]::Matches($text, [regex]::Escape($Old))).Count
    if ($hits -ne 1) {
        throw "[FAIL] $Label 待替换原文出现 $hits 次（期望 1 次）：$Path"
    }
    Write-TextNoBom -Path $Path -Text $text.Replace($Old, $New)
    Write-Host "  [ok]   $Label"
}

Write-Host '=== apply version locks ==='

# ---- 1) torch minor 白名单 ----
$old1 = '__supported_torch_minors__ = ("2.10", "2.11", "2.12", "2.13", "2.14")'
$new1 = '__supported_torch_minors__ = ("2.10", "2.11", "2.12", "2.13", "2.14", "2.15", "2.16")'
Replace-Exact -Path $versionFile -Old $old1 -New $new1 -Label '_version.py supported_torch_minors += 2.15,2.16' -DoneProbe $new1

# ---- 2) C++ 语言级别判定 ----
$old2 = '    return "c++20" if torch_minor == "2.14" else "c++17"'
$new2 = @'
    major, minor = (int(part) for part in torch_minor.split(".")[:2])
    return "c++20" if (major, minor) >= (2, 14) else "c++17"
'@
$probe2 = 'return "c++20" if (major, minor) >= (2, 14) else "c++17"'
Replace-Exact -Path $setupFile -Old $old2 -New $new2 -Label 'setup.py cxx standard >= (2,14)' -DoneProbe $probe2

Write-Host '=== verify ==='
$v = [System.IO.File]::ReadAllText($versionFile)
$s = [System.IO.File]::ReadAllText($setupFile)
if (-not $v.Contains('"2.16"')) { throw '[FAIL] _version.py 未见 2.16' }
if (-not $v.Contains('"2.15"')) { throw '[FAIL] _version.py 未见 2.15' }
if (-not $s.Contains($probe2))  { throw '[FAIL] setup.py 未见新判定' }
if ($s.Contains('torch_minor == "2.14"')) { throw '[FAIL] setup.py 仍残留旧判定' }
Write-Host '  [ok] 两处改动已确认，无残留'
Write-Host '=== done ==='
