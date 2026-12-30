# aimdo XPU H2D 账缺停顿：三轮实测结论

测试机：Intel Arc B580 12G + R5 5600 + 32G，ComfyUI 0.50.0 / torch 2.16.0+xpu，
pin `fb657cb96f67dfa3fa4c507b1525b9de81ca22c4`。
对照组：同 seed `172428574491914`、同参考图、0.7MP/15s、同 env、每次干净重启、每轮只换 dll。

## 现象

`src/hostbuf-file-reader.c:135` 只量账面 `fit_deficit`；`:139-144` 缺则
`vbars_free_all_retired()`（非阻塞，只回收 fence 已完成的页），仍缺则
`vbars_request_reclaim()` 挂账到下一个 owner boundary；`:159-160` 无条件提交
`cuMemcpyHtoDAsync`。缺口被甩给 WDDM，由带睡眠的轮询兜底。

测量打点（`h2d-stall-measure.patch`）实测：41 笔慢拷贝 100% 满足 fit>0 且
post_reclaim_deficit>0，缺口越大等越久（fit=+1.95GB → 73.8s；330~460MB → 25~26s，
误差 <1.5s）；快拷贝 fit<0 全部约 15ms。

## 三轮结果

| 方案 | 改动 | 账缺笔耗时 | 换入抖动 | 出片 |
|---|---|---|---|---|
| 官方基线 | 无 | 偶发 73s | 无 | 15~16 分钟 |
| `h2d-fix-reclaim.patch`（已作废） | `vbars_request_reclaim` → `vbars_free` | 全 15~16ms | 78 笔 fit<=0 各约 3s | 19 分钟未出片 |
| `h2d-fix-sync-reclaim.patch`（已作废） | 改调 `vbars_free_synchronized` | 全 15~16ms | 无 | 30 分钟零进展，死锁 |

第一版：`vbars_free` → `vbars_free_internal`（`src/model-vbar.c:583`）通过
`i->watermark--` 降 watermark，永久缩小工作集，把一次瞬间缺口变成永不恢复的
换入循环。

第二版：`vbars_free_synchronized_except`（`src/model-vbar.c:846`）→
`vbar_freeze_reference_candidates`（`:804`），选页条件 `page_nr > mv->watermark_limit`
（`:820-821`），范围包含 `watermark_limit ~ watermark` 之间仍属当前工作集的页；
判活只有 `pin_count` / `vbar_consumer_held` / `evicting` / `retire_unknown`，没有
`vbars_free_retired_except`（`:964`）那套 `vbar_retire_complete` 的 fence 级完成证明。
`cuCtxSynchronize`（`:864`）后直接 unmap，若仍有队列在访问这些页，GPU 侧永不完成，
该次同步永不返回。

实测卡点：进度条停在 `0/6`；`[AIMDO XPU SYNC] op=context` begin=82 / end=81，差 1，
第 82 次 `cuCtxSynchronize` 永久阻塞；约 30 分钟零推进后手动终止。

## 结论

在 H2D 路径上做“账缺时主动同步回收”两条路都失败，且都比基线差：一条以永久缩小
工作集换取不卡，一条直接死锁。下一步方向不在“缺了怎么补”，而在“缺从哪来”——
同一 seed 同一规格同一环境，为什么有时 41 笔账缺、有时不账缺。

## 复现口径

- 测量打点：`h2d-stall-measure.patch`（保留，纯测量不改行为）
- 产物安装必须整包 `pip install --force-reinstall --no-deps <whl>`，只换 dll 会因
  `provider.json` 的 native sha256 校验失败报 `aimdo_find_loaded_module: failed`
- 启动不加 `--windows-standalone-build`
