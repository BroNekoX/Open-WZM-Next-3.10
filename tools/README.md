# 工具一览

所有脚本都在仓库根执行（`cd wzm && python tools/xxx.py`）。路径只从 [`paths.py`](paths.py) 取。
第三方二进制在 `tools/bin/`（不入库，换机器要重新放）。

## 主流程

| 脚本 | 用途 |
|---|---|
| `check.py` | **门禁**：拼装校验 + Lua 契约 + ABI + split 缓存 + 单测，一条命令；`--quick` 只跑拼装 |
| `pack.py` | **出包**：校验 → 重签 `unpacked/splits/arm.apk` → 组装 `.apks` → 自检产物里的 harness；`--splits-only` 只做前两步 |
| `clean_base.py` | 拼装本体：`status` / `extract`（重摊 split）/ `page`（换启动页）/ `check`（dry-run）/ `lua`（写 arm.apk） |
| `repack_harness.py` | 打包底层：对齐写 zip、重签 arm/base、split 缓存、容器组装；一般不直接调 |
| `dev.py` | 开发循环：`run`（热更 Lua + 重启等 boot-ok）/ `push` / `restart` / `state` / `log` / `crash` / `clean` / `install` |
| `lab.py` | 设备通道：`status` / `log` / `lua` / `code` / `install` / `launch` / `stop` / `gpu`；所有 adb 调用都走它的 `ENV` |
| `crash.py` | 崩溃分诊：tombstone + `crash-ctx.json` + 事件 + 状态 → `reverse/crashes/reports/*.md`；`addr 0x…` 离线查地址 |
| `inventory.py` | 占用盘点；`--dist` 刷新 `dist/MANIFEST.md`（体积/时间/harness sha） |

## 辅助

| 脚本 | 用途 |
|---|---|
| `verify_baseline.py <A.apks> <B.apks>` | 比较两个包里注入的 harness 是否一致（打印 sha256 + IDENTICAL/DIFFERENT） |
| `check_page.py [src/web/index.html]` | 启动页 HTML 的离线自检 |
| `bc.py` | harness 片段的字节级比较小工具 |

## 不在主流程

`fps.sh`、`perf.sh`、`probe.sh`：设备侧帧率/CPU/探针采样。

## 逆向

逆向辅助脚本在 [`../reverse/tools/`](../reverse/tools/)（PC 映射、xref、ELF/eh_frame 解析、
JS/Lua 对比、apk split 对比……）；表与导出在 `reverse/data/`。
