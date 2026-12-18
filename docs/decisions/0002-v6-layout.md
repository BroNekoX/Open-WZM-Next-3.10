# 0002 · v6 目录重排：按「生命周期」分层，路径收进一个契约文件

日期：2026-12-13　状态：已实施　取代：[0001](0001-project-layout.md)

## 背景

0001 把「可编辑源 / 生成物 / 归档」分开了，但 5.x 一路加功能之后，同一种东西散在多个地方：

- 成品包在 `release/`，最新的却在 `work/out/`（`abi/baseline.json` 指向后者）；
- 摊开的 split 在 `work/splits/`，可它是「解包产物」，却又被当装机源；
- 逆向结论在 `docs/reverse/`，逆向数据在 `work/analysis`、`work/research`、`work/tmp/*`，
  崩溃报告在 `docs/forensics/`、`work/crash/`，玩家日志在 `logs/`；
- 工具二进制、一次性探针、模板线产物全在 `work/tools`、`work/tmp`、`src/agent` 里混着；
- 每一处路径都硬编码在各个脚本里，搬一次要改六个文件，改漏一个就静默用错底包。

结果：**同一个问题有三四个可能的位置**，弱模型和新人都会改到不生效的那份（模板线那次白改一整轮）。

## 决定

1. 顶层按生命周期分成八个目录：`src/`（源）、`abi/`（契约）、`tools/`（工具）、`tests/`（检查）、
   `dist/`（成品，保留）、`unpacked/`（解包，可重建）、`reverse/`（逆向成果）、`work/`（可再生产物，可删），
   外加只读的 `ref/` 与 `archive/`。
2. 路径一律从 `tools/paths.py` 取；搬目录只改这个文件。
3. 模板线（`build.py` / `validate.py` / `lab_startup.template.js` / `check_generated.js`）
   整体移到 `archive/build-line/`，对外只说一条出包路径（`clean_base` + `pack`）。
4. 门禁收敛成一条命令 `python tools/check.py`；出包收敛成 `python tools/pack.py`。
5. 迁移一次做完，旧目录在同一份改动里删除/归档（见 `docs/STRUCTURE.md` §4 对照表）。

## 后果

- 「东西该放哪」不用查文档：按生命周期就能判断；`work/` 可以随时整个删掉。
- 搬家变成一处改动 + 一次 `check`：2026-12-13 的重排验证了产物**逐字节不变**
  （harness 658,757 B / sha256 `5f3f9eac…`，与迁移前一致；容器里 5 个 split 的 CRC 与
  已发布的 v6.0.0-Beta2 完全一致）。
- 代价：`check.py` 与 `pack.py` 是新增的一层编排，它们的失败路径必须自己测（`pack.py` 会自检产物）。
- 代价：`archive/` 里的历史脚本仍然按旧路径写死，只能当读材料，不能直接跑。
