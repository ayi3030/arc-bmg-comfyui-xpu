#!/usr/bin/env python3
"""校验 kitchen 的两个 wheel：canonical 版本、provider 锚、payload 完整性。

单独成文件而不是写在 workflow 的 heredoc 里，避免 YAML 缩进把 python 代码弄坏。
"""
from __future__ import annotations

import argparse
import glob
import json
import sys
import zipfile


def fail(msg: str) -> None:
    print(f"[FAIL] {msg}", file=sys.stderr)
    raise SystemExit(1)


def metadata_version(wheel: str) -> str:
    with zipfile.ZipFile(wheel) as zf:
        metas = [n for n in zf.namelist() if n.endswith(".dist-info/METADATA")]
        if not metas:
            fail(f"no METADATA in {wheel}")
        for line in zf.read(metas[0]).decode("utf-8").splitlines():
            if line.startswith("Version:"):
                return line.split(":", 1)[1].strip()
    fail(f"no Version line in {wheel}")
    return ""


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True, help="wheel 所在目录")
    ap.add_argument("--expect", required=True, help="期望版本，例如 0.2.45")
    args = ap.parse_args()

    canon = sorted(glob.glob(f"{args.dir}/comfy_kitchen-*.whl"))
    if not canon:
        fail(f"comfy_kitchen wheel 未产出（{args.dir}）")
    cw = canon[-1]
    cv = metadata_version(cw)
    print(f"canonical: {cw}\n  Version: {cv}")
    if cv != args.expect:
        fail(f"canonical 版本应为 {args.expect}，实际 {cv}")

    with zipfile.ZipFile(cw) as zf:
        names = zf.namelist()
    if "comfy_kitchen/__init__.py" not in names:
        fail("comfy_kitchen/__init__.py 缺失")
    print(f"  payload entries: {len(names)}")

    prov = sorted(glob.glob(f"{args.dir}/comfy_kitchen_xpu_runtime-*.whl"))
    if not prov:
        fail(f"provider wheel 未产出（{args.dir}）")
    pw = prov[-1]
    print(f"provider: {pw}")
    if f"-{args.expect}-" not in pw:
        fail(f"provider wheel 文件名版本不是 {args.expect}：{pw}")

    with zipfile.ZipFile(pw) as zf:
        mfs = [n for n in zf.namelist() if n.endswith("provider.json")]
        if not mfs:
            fail("provider wheel 内没有 provider.json")
        manifest = json.loads(zf.read(mfs[0]).decode("utf-8"))

    anchor = manifest["canonical_distribution"]["compatible_versions"]
    print(f"  compatible_versions: {anchor}")
    if anchor != [args.expect]:
        fail(f"锚应为 ['{args.expect}']，实际 {anchor}")

    rt = manifest["runtime"]
    print(
        "  runtime: torch={} targets={} platforms={}".format(
            rt["torch_version"], rt["xpu_targets"], rt["platforms"]
        )
    )
    if rt["torch_version"] != "2.16.0+xpu":
        fail(f"torch_version 应为 2.16.0+xpu，实际 {rt['torch_version']}")
    if rt["xpu_targets"] != ["bmg"]:
        fail(f"xpu_targets 应为 ['bmg']，实际 {rt['xpu_targets']}")

    print("[ok] kitchen wheels 校验通过")


if __name__ == "__main__":
    main()
