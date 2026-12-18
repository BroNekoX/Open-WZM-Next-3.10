# 0001 · 目录与构建入口重排

日期：2026-12-04　状态：**已过期**（被 [0002](0002-v6-layout.md) 取代；保留以示演进过程）

## 背景

此前版本目录 `src/d10 … src/d80` 每个都是一份完整快照：JS 里内嵌两份 Lua 字面量，
同一条逻辑同时存在于「可编辑的 .lua」和「真正被构建的 .js 字面量」两处。后果：

- 改错地方不会报错，只是没生效；
- 一次性生成脚本（make_dNN / patch_vNN）越积越多，没人知道哪条路径有效；
- 出包入口有三个（build.py / build_d78.py / make_dNN.py），行为不一致。

## 决定

1. `src/` 只保留唯一可编辑源：`agent/`（JS 模板）、`lua/`（两份 Lua）、`native/`。
2. 历史版本整体归档到 `archive/versions/dNN/`，不再参与构建。
3. 生成物只写 `work/build/<ver>/`，模板里用 `null; /* GENERATED:... */` 占位。
4. 构建入口收敛为 `tools/build.py`，校验为 `tools/validate.py`。
5. 逆向偏移集中到 `abi/3.10-cn.json`，由 `tests/abi/verify_offsets.py` 核对。

## 后果

- 弱模型也只需要知道：改 `src/` → 跑 build → 跑 validate。
- 手改产物、忘记重新构建、把 Lua 改在错的地方，都会被校验抓住。
- 代价：迁移后若启用版本控制，需要一次大提交（本仓库当前未启用）。

## 后来发生了什么（2026-12-13 补记）

第 4 条「构建入口收敛为 `tools/build.py`」只在 5.x 早期成立。5.0 之后实际出包路径换成了
「基线 apks 原样 + 受控拼装」（`tools/clean_base.py` + `tools/repack_harness.py`），
`build.py` 那条模板线不再进发布包，已整体归档到 `archive/build-line/`。
本文件其余结论（唯一可编辑源、生成物不手改、偏移集中到 `abi/`）仍然有效。
