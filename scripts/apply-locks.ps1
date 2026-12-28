# 版本锁类声明改动（只改这一处，其它一律不动）
#   omni_xpu_kernel/_version.py  __supported_torch_minors__ 追加 "2.15","2.16"
#
# 为什么不动 setup.py 的 C++ 语言级别：
#   上游判定是 `"c++20" if torch_minor == "2.14" else "c++17"`，即 2.15/2.16 本该走 c++17。
#   2026-12-27 的首轮我把判定改成 `>= (2,14)`，让 2.15/2.16 走 c++20，结果 sycl-tla 的 CUTE
#   头在 c++20 下触发 libc++ 的 "is_reference cannot be specialized"（N5014 [meta.rqmts]/4），
#   编译直接失败。torch 2.x 的 ABI 是 c++17，历史上 2.15 也是用 c++17 编出来并跑通的。
#   所以这一处保持上游原样，不加改动。
#
# 原则：精确匹配、出现次数必须为 1、幂等；匹配不上就失败退出，不做模糊替换。
param(
    [string]$KernelRoot = "D:\b\llm-scaler\omni\omni_xpu_kernel"
)

$ErrorActionPreference = 'Stop'

$versionFile = Join-Path $KernelRoot 'omni_xpu_kernel\_version.py'
if (-not (Test-Path -LiteralPath $versionFile)) { throw "[FAIL] 源文件不存在：$versionFile" }

function Write-TextNoBom {
    param([string]$Path, [string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

Write-Host '=== apply version locks ==='

# ---- torch minor 白名单 ----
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

Write-Host '=== verify ==='
$v = [System.IO.File]::ReadAllText($versionFile)
if (-not $v.Contains('"2.15"')) { throw '[FAIL] _version.py 未见 2.15' }
if (-not $v.Contains('"2.16"')) { throw '[FAIL] _version.py 未见 2.16' }
$setupFile = Join-Path $KernelRoot 'setup.py'
if (Test-Path -LiteralPath $setupFile) {
    $s = [System.IO.File]::ReadAllText($setupFile)
    if ($s.Contains('>= (2, 14)')) { throw '[FAIL] setup.py 仍残留上一轮的错误改动（c++20 会打断 CUTE 编译）' }
    Write-Host '  [ok] setup.py 保持上游原样（2.15/2.16 走 c++17）'
}
Write-Host '  [ok] 改动已确认'
Write-Host '=== done ==='
