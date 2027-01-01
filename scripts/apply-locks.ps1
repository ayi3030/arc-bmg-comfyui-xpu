# kernel 编译参数声明改动（torch 2.14 栈：只剩一处）
#   上游 intel/llm-scaler pin 967cc5a 原生支持 torch 2.14，不再需要改版本白名单与 C++ 标准：
#     - omni_xpu_kernel/_version.py  __supported_torch_minors__ 已含 "2.14"
#     - omni_xpu_kernel/setup.py     get_torch_cxx_standard: 2.14 走 c++20
#   唯一改动：omni_xpu_kernel/setup.py  Windows CUTE 编译参数追加 -Wno-invalid-specialization。
#     windows-2025 runner 的 MSVC 14.52 STL 给 std::is_reference 打了 [[_Clang::__no_specializations__(...)]],
#     sycl-tla 的 cute/container/array_subbyte.hpp 对 is_reference<cute::subbyte_reference<T>>
#     做偏特化，clang 发 warn_invalid_specialization（DefaultError 诊断）→ 编译失败。
#     该诊断属 clang 的 invalid-specialization 组，-Wno-invalid-specialization 可关闭；
#     上游同一条 icx 命令里已有 -Wno-ignored-attributes / -Wno-deprecated-declarations。
#
# 原则：精确匹配、出现次数必须为 1、幂等；匹配不上就失败退出，不做模糊替换。
param(
    [string]$KernelRoot = "D:\b\llm-scaler\omni\omni_xpu_kernel"
)

$ErrorActionPreference = 'Stop'

$versionFile = Join-Path $KernelRoot 'omni_xpu_kernel\_version.py'
$setupFile = Join-Path $KernelRoot 'setup.py'
if (-not (Test-Path -LiteralPath $versionFile)) { throw "[FAIL] 源文件不存在：$versionFile" }
if (-not (Test-Path -LiteralPath $setupFile)) { throw "[FAIL] 源文件不存在：$setupFile" }

function Write-TextNoBom {
    param([string]$Path, [string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

Write-Host '=== apply version locks (torch 2.14.x stack) ==='

# ---- 0) 确认上游 2.14 支持原样存在（不改） ----
$v = [System.IO.File]::ReadAllText($versionFile)
$upstreamWhitelist = '__supported_torch_minors__ = ("2.10", "2.11", "2.12", "2.13", "2.14")'
if (-not $v.Contains($upstreamWhitelist)) { throw '[FAIL] _version.py 不是上游 2.14 白名单原样' }
if ($v.Contains('"2.15"') -or $v.Contains('"2.16"')) { throw '[FAIL] _version.py 残留旧栈 2.15/2.16 白名单改动' }
Write-Host '  [ok]   _version.py supported_torch_minors 上游原样（含 2.14）'

$s = [System.IO.File]::ReadAllText($setupFile)
$upstreamStd = 'return "c++20" if torch_minor == "2.14" else "c++17"'
if (-not $s.Contains($upstreamStd)) { throw '[FAIL] setup.py get_torch_cxx_standard 不是上游原样' }
if ($s.Contains('>= (2, 14)')) { throw '[FAIL] setup.py 残留旧栈错误改动（>= (2,14)）' }
Write-Host '  [ok]   setup.py get_torch_cxx_standard 上游原样（2.14 -> c++20）'

# ---- 1) setup.py: Windows CUTE 参数追加 -Wno-invalid-specialization ----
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
    Write-TextNoBom -Path $setupFile -Text $s
    Write-Host '  [ok]   setup.py Windows CUTE 参数 += -Wno-invalid-specialization'
}

Write-Host '=== verify ==='
$s = [System.IO.File]::ReadAllText($setupFile)
if (-not $s.Contains($upstreamStd)) { throw '[FAIL] setup.py get_torch_cxx_standard 不再完整' }
$flagCount = ([regex]::Matches($s, [regex]::Escape($flagNeedle))).Count
if ($flagCount -ne 1) { throw "[FAIL] setup.py -Wno-invalid-specialization 出现 $flagCount 次（期望 1 次）" }
Write-Host '  [ok] setup.py 编译参数声明已确认'
Write-Host '=== done ==='
