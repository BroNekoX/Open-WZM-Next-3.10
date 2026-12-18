# 目录结构与路径契约

> 2026-12-13 重排（v6.0.0-Beta2 之后）。旧结构里 `release/` `work/out` `work/splits`
> `work/tmp` `docs/reverse` `logs` `otherwzm` 七处都在放东西，靠记忆区分；现在按**生命周期**分：
> 源 / 契约 / 成品 / 解包 / 逆向 / 只读素材 / 可再生产物 / 历史。

## 1. 顶层目录，各管一件事

| 目录 | 生命周期 | 放什么 | **不许放什么** |
|---|---|---|---|
| `src/` | 手写 | 唯一可编辑源：`lua/`（引导体+页面）、`js/`（GENERATED 块）、`web/`（启动页）、`native/`（C 边界） | 生成物、任何 `.apk`/`.so` |
| `abi/` | 手写 | 机器契约：`3.10-cn.json`（偏移/原型）、`baseline.json`（打包基线指针） | 说明性长文（写 `reverse/findings/`） |
| `tools/` | 手写 | 可执行工具；`tools/bin/` 放第三方二进制（apksigner、adb、ghidra，不入库）；`tools/configs/` 放设备侧 config 预设 | 分析结论、一次性脚本（进 `archive/tools/`） |
| `tests/` | 手写 | 离线检查：`lua/`（契约）、`abi/`（偏移）、`python/`（拼装纯函数单测） | 需要连设备才能跑的检查 |
| `dist/` | 生成，**保留** | `release/<ver>/`（对外包）、`internal/<ver>.apks`（迭代包）、`keys/`（签名）、`MANIFEST.md` | 中间产物、临时容器 |
| `unpacked/` | 生成，可重建 | `splits/`（5 个 split + `.base`/`.harness.json`）、`harness/`（`baseline.js`/`current.js`）、`baseline-5.0.0-Beta8/`（原版对照）、`reference/`（别人家/旧版本的解包） | 成品包（那是 `dist/`） |
| `reverse/` | 手写 + 采集 | `findings/`（结论，标证据等级）、`data/`（表/导出）、`crashes/`（报告+玩家日志+inbox）、`tools/`（逆向脚本） | 会进发布包的代码 |
| `ref/` | **只读** | `libs/`（`libgame.so` 等原库）、`openwzm/`（函数边界/交叉引用表）、`thirdparty/`（别人的包） | 任何改动（要改就新建文件） |
| `work/` | 生成，**随时可删** | `tmp/`（adb 临时目录、`check` 的 dry-run 输出） | 唯一副本（成品、基线、密钥都不许只在这里） |
| `archive/` | 只读历史 | 旧文档、旧版本素材、旧工作台、模板线（`build-line/`）、迁移脚本 | 活代码 |

## 2. 路径契约：`tools/paths.py`

所有工具都从这里取路径，**没有第二个地方硬编码目录**。搬家的正确做法：

1. 改 `tools/paths.py` 里的常量；
2. `python tools/check.py` 必须仍然 PASS（拼装结果必须逐字节不变）；
3. 更新 `abi/baseline.json` 与 `unpacked/splits/.base`（后者是「split 缓存来自哪个基线」的证据）；
4. 在同一份改动里更新本文与 `README.md` 的目录树。

要点：

- 路径是**相对仓库根**的字符串；每个工具自己在 `main` 里 `os.chdir(ROOT)`。
  不要在 import 时 chdir 或建目录（会让单测互相污染）。
- `unpacked/splits/.base` 存的是基线 `.apks` 的绝对路径。它一旦和 `abi/baseline.json`
  不一致，`check.py` 会 FAIL、`pack.py` 会拒绝开工 —— 因为 `ensure_splits()` 会重摊 split，
  把已经换好的启动页（`base.apk` 里的 `index.html`）覆盖回基线原版。

## 3. 数据流

```
abi/baseline.json ──> dist/release/v5.0.0-Beta8/*.apks
                            │
        clean_base extract ─┴─> unpacked/splits/{base,arm,asset,en,xx}.apk
                            │
src/lua/*.lua ──────────────┤
src/js/*.js  ──────────────┤─> clean_base.assemble_harness() ─> unpacked/harness/current.js
src/web/index.html ────────┘                                        │
                            clean_base page ─> base.apk（换掉启动页并重签）
                                                                     v
                                          repack_harness.build_arm ─> unpacked/splits/arm.apk
                                                                     │
                                          pack.py zip_splits ────────┴─> dist/release|<internal>/<ver>.apks
                                                                     └─> <ver>.apks.manifest.json
```

`unpacked/harness/baseline.js` 是从基线包里抠出来的**原版 harness 缓存**，带 sha256 pin
（`clean_base.BASE_HARNESS_SHA256`）；它同时是「Lua 契约检查」里 `_G` 写入方的证据来源。

## 4. 旧结构 → 新结构（迁移对照）

| 旧位置 | 新位置 |
|---|---|
| `release/<ver>/`、`release/wzm.keystore` | `dist/release/<ver>/`、`dist/keys/wzm.keystore` |
| `work/out/*.apks` | `dist/release/v6.0.0-Beta2/`、`dist/internal/` |
| `work/splits/` | `unpacked/splits/` |
| `work/tmp/{clean_check/base_harness.js,harness_spliced.js}` | `unpacked/harness/{baseline.js,current.js}` |
| `work/tmp/beta8*`、`b8_*`、`base_b8.apk` | `unpacked/baseline-5.0.0-Beta8/` |
| `work/tmp/{foreign,foreign_new}`、`work/ref_omni`、`work/refsrc`、`ref/unpacked` | `unpacked/reference/` |
| `docs/reverse/*.md`、`work/analysis`、`work/research` | `reverse/findings/` |
| `crash-analysis.md`、`docs/forensics/`、`work/crash/*.md` | `reverse/crashes/` |
| `logs/<ver>/`（玩家导出的 WZM-logs） | `reverse/crashes/logs/<ver>/` |
| `work/tools/*.py`、`tools/{map_pcs,find_writer,find_newstate}.py` | `reverse/tools/` |
| `work/tools/{android-14,platform-tools,ghidra}` | `tools/bin/` |
| `work/configs/` | `tools/configs/` |
| `tools/{build.py,validate.py}`、`src/agent/lab_startup.template.js`、`tests/js/check_generated.js` | `archive/build-line/`（模板线，**不进发布包**） |
| `work/build/dNN/` | `archive/build/dNN/` |
| `work/tmp/{bots,map38,brc,sdmixer,audio-ui,gfx-mod,snddeep,mappack,modtest}` | `archive/workbench/`（旧实验工作台） |
| `work/tmp/` 里的一次性探针、截图、patch | `archive/workbench/scratch-20261212/` |
| `docs/{HANDOVER*.md,triage-beta4.md,optimization-d77.md,v6-plan.md}`、`最新版.md`（d164） | `archive/docs/` |
| `otherwzm/` | `ref/thirdparty/otherwzm/` |

一次性迁移脚本与日志：`archive/tools/migrate-layout-20261213.{py,log}`。

> **`src/` 里的历史注释没有跟着改路径**（例如 `src/js/br_infil.js` 里还写着
> `src/agent/lab_startup.template.js`）：`src/lua/*.lua` 与 `src/js/*.js` 的**每一个字节都会进产物**，
> 改注释等于改发布包的字节。为了保住「当前源码 → 逐字节重建已发布的 v6.0.0-Beta2」
> 这个可验证性质，注释按上表自行对照，等下次真有功能改动时再一并更新。

## 5. 清理规则（哪些能删、哪些不能）

**能删**（可重建，删了不心疼）：`work/tmp/*`、`unpacked/splits/*.apk`（重摊 20 秒）、
`unpacked/harness/*.js`、`archive/workbench/*`、`__pycache__`/`*.pyc`。

**不能删**：`dist/` 里的任何包、`dist/keys/`、`abi/baseline.json`、`ref/lib*`、
`unpacked/splits/.base` 与 `.harness.json`（它们是「这份缓存是怎么来的」的证据）。

`python tools/inventory.py` 会按目录给出占用排行，`--dist` 刷新 `dist/MANIFEST.md`。
脚本只统计、不删除：清东西由人决定。
