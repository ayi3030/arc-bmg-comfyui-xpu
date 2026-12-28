# 版本锁类声明改动（全部，三处；其它一律不动）
#   1) omni_xpu_kernel/_version.py  __supported_torch_minors__ 追加 "2.15","2.16"
#   2) omni_xpu_kernel/setup.py     get_torch_cxx_standard: 2.15/2.16 也走 c++20
#      torch 2.16 的 torch/all.h 用 #error 硬性要求 _MSVC_LANG >= 202002L（C++20），
#      上游 `"c++20" if torch_minor == "2.14" else "c++17"` 对 2.16 不成立。
#   3) omni_xpu_kernel/setup.py     Windows CUTE 编译参数: 追加 -Wno-invalid-specialization
#      MSVC 14.52 的 STL 给 std::is_reference 打了 [[_Clang::__no_specializations__(...)]]，
#      sycl-tla 的 cute/container/array_subbyte.hpp 对 is_reference<cute::subbyte_reference<T>>
#      做偏特化，clang 发 warn_invalid_specialization（DefaultError）诊断 → 编译失败。
#      该诊断属 clang 的 invalid-specialization 组，-Wno-invalid-specialization 可关闭；
#      上游同一条 icx 命令里已有 -Wno-ignored-attributes / -Wno-deprecated-declarations。
#
# 原则：精确匹配、出现次数必须为 1、幂等；匹配不上就失败退出，不做模糊替换。
param(
    [string]$KernelRoot = "D:\b\llm-scaler\omni\omni_xpu_kernel"
)

$ErrorActionPreference = 'Stop'

$versionFile = Join-Path $KernelRoot 'omni_xpu_kernel\_version.py'
if (-not (Test-Path -LiteralPath $versionFile)) { throw "[FAIL] 源文件不存在：$versionFile" }
$setupFile = Join-Path $KernelRoot 'setup.py'
if (-not (Test-Path -LiteralPath $setupFile)) { throw "[FAIL] 源文件不存在：$setupFile" }

function Write-TextNoBom {
    param([string]$Path, [string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

Write-Host '=== apply version locks ==='

# ---- 1) torch minor 白名单 ----
$old1 = '__supported_torch_minors__ = ("2.10", "2.11", "2.12", "2.13", "2.14")'
$new1 = '__supported_torch_minors__ = ("2.10", "2.11", "2.12", "2.13", "2.14", "2.15", "2.16")'
$text = [System.IO.File]::ReadAllText($versionFile)
if ($text.Contains($new1)) {
    Write-Host '  [skip] _version.py supported_torch_minors 已是目标形态'
} else {
    $hits = ([regex]::Matches($text, [regex]::Escape($old1))).Count
    if ($hits -ne 1) { throw "[FAIL] _version.py 待替换原文出现 $hits 次（期望 1 次）" }
    Write-TextNoBom -Path $versionFile -Text $text.Replace($old1, $new1)
    Write-Host '  [ok]   _version.py supported_torch_minors += 2.15,2.16'
}

# ---- 2) setup.py: C++ 标准 2.14/2.15/2.16 -> c++20 ----
$s = [System.IO.File]::ReadAllText($setupFile)
$changed = $false

$oldStd = 'return "c++20" if torch_minor == "2.14" else "c++17"'
$newStd = 'return "c++20" if torch_minor in ("2.14", "2.15", "2.16") else "c++17"'
if ($s.Contains($newStd)) {
    Write-Host '  [skip] setup.py get_torch_cxx_standard 已是目标形态'
} else {
    $hits = ([regex]::Matches($s, [regex]::Escape($oldStd))).Count
    if ($hits -ne 1) { throw "[FAIL] setup.py get_torch_cxx_standard 待替换原文出现 $hits 次（期望 1 次）" }
    $s = $s.Replace($oldStd, $newStd)
    $changed = $true
    Write-Host '  [ok]   setup.py get_torch_cxx_standard: 2.14/2.15/2.16 -> c++20'
}

# ---- 3) setup.py: Windows CUTE 参数追加 -Wno-invalid-specialization ----
$flagNeedle = '"-Wno-invalid-specialization",'
if ($s.Contains($flagNeedle)) {
    Write-Host '  [skip] setup.py Windows CUTE 参数已含 -Wno-invalid-specialization'
} else {
    $pat = '(?m)^(?<ind>[ \t]*)"-Wno-deprecated-declarations",[ \t]*\r?\n(?<ind2>[ \t]*)"/DNOMINMAX",'
    $ms = [regex]::Matches($s, $pat)
    if ($ms.Count -ne 1) { throw "[FAIL] setup.py Windows CUTE 参数锚点出现 $($ms.Count) 次（期望 1 次）" }
    $evaluator = [System.Text.RegularExpressions.MatchEvaluator]{
        param($m)
        $ind = $m.Groups['ind'].Value
        $ind2 = $m.Groups['ind2'].Value
        $nl = if ($m.Value.Contains("`r`n")) { "`r`n" } else { "`n" }
        $ind + '"-Wno-deprecated-declarations",' + $nl + $ind + '"-Wno-invalid-specialization",' + $nl + $ind2 + '"/DNOMINMAX",'
    }
    $s = [regex]::Replace($s, $pat, $evaluator)
    $changed = $true
    Write-Host '  [ok]   setup.py Windows CUTE 参数 += -Wno-invalid-specialization'
}

if ($changed) { Write-TextNoBom -Path $setupFile -Text $s }

Write-Host '=== verify ==='
$v = [System.IO.File]::ReadAllText($versionFile)
if (-not $v.Contains('"2.15"')) { throw '[FAIL] _version.py 未见 2.15' }
if (-not $v.Contains('"2.16"')) { throw '[FAIL] _version.py 未见 2.16' }
$s = [System.IO.File]::ReadAllText($setupFile)
if (-not $s.Contains($newStd)) { throw '[FAIL] setup.py get_torch_cxx_standard 未生效' }
if ($s.Contains('torch_minor == "2.14"')) { throw '[FAIL] setup.py 仍残留旧标准判定' }
if ($s.Contains('>= (2, 14)')) { throw '[FAIL] setup.py 残留上一轮错误改动（>= (2,14)）' }
$flagCount = ([regex]::Matches($s, [regex]::Escape($flagNeedle))).Count
if ($flagCount -ne 1) { throw "[FAIL] setup.py -Wno-invalid-specialization 出现 $flagCount 次（期望 1 次）" }
Write-Host '  [ok] _version.py / setup.py 三处声明均已确认'
Write-Host '=== done ==='