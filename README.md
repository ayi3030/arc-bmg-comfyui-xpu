# arc-bmg-comfyui-xpu

ComfyUI 侧 Intel XPU 组件的自建出包仓库：目标是 Intel 官方仓库更新后，把这个仓库交给任意智能体，就能按固定 pin 把整套 wheel / 节点包编出来、装进去。

**架构线只有一条：`bmg`。** 覆盖整个 Battlemage 系列（Arc B580 `0xE20B` / Arc Pro B60 `0xE211` / Arc Pro B70 `0xE223` / Arc Pro B50 `0xE212`），内核在启动时按 PCI ID 自动识别型号，不按单一型号裁剪。

## 目标栈

| 项 | 版本 |
|---|---|
| PyTorch | `2.16.0+xpu` |
| ComfyUI | `0.50.0` |
| oneAPI | `2026.2.0` |
| Python | `3.13` |
| XPU target | `bmg` |

## 组件清单与出处

全部 pin 见 [`versions.yaml`](versions.yaml)，来源是 `intel/llm-scaler` 的 `omni/build.sh`。

| 组件 | 出处 | 产出 |
|---|---|---|
| `omni_xpu_kernel` | `intel/llm-scaler` | wheel：`_C.pyd` + `lgrf_sdp.pyd` + `cute_fmha_torch.pyd` + `.libs/dnnl.dll` |
| `oneDNN` | `uxlfoundation/oneDNN` @ `03c022d3` | 编进 kernel 的 `.libs/`，不单独出包 |
| `sycl-tla` | `intel/sycl-tla` @ `2fc09973` | 仅编译依赖 |
| `ComfyUI-OmniXPU` | `intel/llm-scaler` | 目录 zip，拷进 `custom_nodes` |
| `comfy-kitchen-xpu` | `xiangyuT/comfy-kitchen-xpu` | canonical wheel + provider wheel `0.2.45` |
| `comfy-aimdo-xpu` | `xiangyuT/comfy-aimdo-xpu` | `aimdo_xpu.dll` + canonical `0.6.2` + provider wheel `0.6.2`（**只装 provider，canonical 只做构建输入**） |
| `ComfyUI-GGUF-XPU` | `xiangyuT/ComfyUI-GGUF-XPU` | 目录 zip，纯 Python |
| `ComfyUI-nunchaku-XPU` | `xiangyuT/ComfyUI-nunchaku-XPU` | 目录 zip，纯 Python |
| `comfy-mono-decode-xpu` | `xiangyuT/comfy-mono-decode-xpu` | 目录 zip，纯 Python |

**只编三个：kernel、oneDNN（kernel 依赖）、aimdo 的 dll。** 其余是拷贝或纯 Python 打包。

Sol-Attn 不在此清单：`ComfyUI 0.35.0+` 已内置 `Model Sparse Attention` 节点，旧的 `ComfyUI-SolAttn*` 插件会被弃用并抢注册同名 attention 函数，**不要装**；`install-local.ps1` 会检测残留并拦下。

## 目录结构

```
.github/workflows/
  kernel.yml      # 编 omni_xpu_kernel（含 oneDNN / CUTE / lgrf_sdp）
  aimdo.yml       # 编 aimdo_xpu.dll + canonical + provider
  providers.yml   # kitchen canonical + provider（纯 Python，ubuntu runner）
  nodes.yml       # 打包 OmniXPU / GGUF / nunchaku / mono-decode 四个目录
scripts/
  build-kernel.cmd         # 单 cmd 会话，照抄 WHL_BUILD_INSTALL.md 第 6 节
  build-aimdo.cmd          # 编译/链接照抄 upstream build-windows-xpu.cmd
  apply-locks.ps1          # kernel 的三处版本锁声明（白名单 + C++ 标准 + CUTE 诊断抑制）
  apply-aimdo-locks.ps1    # aimdo 的一处版本号口径改动
  apply-kitchen-locks.ps1  # kitchen 的一处版本号声明改动
  verify_kitchen_wheels.py # 断言 canonical 版本与 provider 锚
  install-local.ps1        # 本地安装：前置校验 → 备份 → 装 → 装后复核
versions.yaml              # 全部 pin 与产物清单
```

## 版本锁改动（全部，一共五处）

| 文件 | 改动 | 依据 |
|---|---|---|
| `omni_xpu_kernel/_version.py` | `__supported_torch_minors__` 追加 `"2.15","2.16"` | 上游白名单只写到 2.14 |
| `omni_xpu_kernel/setup.py` `get_torch_cxx_standard` | `"2.14","2.15","2.16"` 走 `c++20`（其余仍 `c++17`） | torch 2.16 的 `torch/all.h` 用 `#error` 硬性要求 `_MSVC_LANG >= 202002L` |
| `omni_xpu_kernel/setup.py` Windows CUTE 编译参数 | 在 `-Wno-ignored-attributes`、`-Wno-deprecated-declarations` 后追加 `-Wno-invalid-specialization` | MSVC 14.52 STL 给 `std::is_reference` 打了 `_Clang::__no_specializations__`；CUTE 的 `array_subbyte.hpp` 对该模板做偏特化，clang 发 `warn_invalid_specialization`（DefaultError，属 `invalid-specialization` 组），该开关可关闭 |
| `comfy-aimdo/setup.py` | `_port_build`：无 commit、非 dirty 时返回空串（让源 wheel 版本正好是 `0.6.2`，provider 锚才是 `["0.6.2"]`） | 版本号锚 |
| `comfy-kitchen/pyproject.toml` | `version = "0.2.41"` → `"0.2.45"`（版本号是对齐口径，不是实现版本） | 对齐 ComfyUI 0.50.0 的 kitchen 版本 |

除此之外不改任何上游代码。kernel 的 `setup.py` 两处改动必须成对：C++17 下 torch 2.16 头文件直接 `#error`；C++20 下 CUTE 的 `is_reference` 偏特化被 clang 当错误，需 `-Wno-invalid-specialization` 抑制。


## 怎么跑

四个 workflow 都是 `workflow_dispatch`，也可以 push 对应文件触发：

```powershell
gh workflow run kernel.yml    -R ayi3030/arc-bmg-comfyui-xpu
gh workflow run aimdo.yml     -R ayi3030/arc-bmg-comfyui-xpu
gh workflow run providers.yml -R ayi3030/arc-bmg-comfyui-xpu
gh workflow run nodes.yml     -R ayi3030/arc-bmg-comfyui-xpu
```

产物在 Actions 的 artifact 里：`kernel-wheel`、`aimdo-provider-wheel`、`kitchen-wheels`、`node-packages`。

## 本地安装

```powershell
# 先装实验副本（E:\AIwork\ComfyUI_xpu_latest），验证通过后再对现役跑同一条命令
# 先只校验，不动手
powershell -ExecutionPolicy Bypass -File scripts\install-local.ps1 `
    -ComfyRoot "E:\AIwork\ComfyUI_xpu_latest" -DistDir "E:\AIwork\_xpu_build_env\dist" -DryRun

# 确认无误再真装
powershell -ExecutionPolicy Bypass -File scripts\install-local.ps1 `
    -ComfyRoot "E:\AIwork\ComfyUI_xpu_latest" -DistDir "E:\AIwork\_xpu_build_env\dist"
```

脚本会先校验 python 3.13 / torch `2.16.0+xpu` / 4 个 wheel 与 4 个 zip 是否齐全 / 有无旧 SolAttn 残留，全部通过才动手；动手前把 `pip freeze` 和 `custom_nodes` 清单落到 `_backup\install-<时间戳>\`，装完逐项复核版本。

**官方 `comfy-aimdo` 一律不覆盖**：脚本从 `ComfyUI\requirements.txt` 读 pin（0.50.0 是 `comfy-aimdo==0.6.2`），发现已装版本不等于 pin、或 `site-packages\comfy_aimdo` 里出现 `aimdo_xpu.dll` / `native_owner.py`（说明被本仓库编的 canonical 包覆盖过），就从 PyPI 装回 `--no-deps` 的 pin 版本，只额外装 provider。节点 zip 解压后会自动补 `requirements.txt`，nunchaku 再做一次 `-e` editable 安装（它的包体在节点目录内）。

启动 bat 需要：

```
set OMNI_ATTN_BACKEND=cute
set OMNI_XPU_NA3D_SKU=bmg
--enable-dynamic-vram
```

## 验收标准

kernel wheel 必须含四个条目，缺一不算成功：

- `omni_xpu_kernel/_C.cp313-win_amd64.pyd`
- `omni_xpu_kernel/lgrf_uni/lgrf_sdp.cp313-win_amd64.pyd`
- `omni_xpu_kernel/cute/cute_fmha_torch.cp313-win_amd64.pyd`（需 `OMNI_XPU_REQUIRE_CUTE=1`）
- `omni_xpu_kernel/.libs/dnnl.dll`

`workflow` 里的 verify 步骤会逐条断言，缺项直接 fail。

aimdo 必须报 `comfy_aimdo` 的 METADATA `Version: 0.6.2`，provider wheel 名里带 `-0.6.2-`；kitchen 必须报 `0.2.45` 且 provider 的 `compatible_versions` 正好是 `["0.2.45"]`。缺一 fail。
