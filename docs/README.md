# 文档索引

**只默认读这里列出的现行文档。** 旧计划、旧版本快照和一次性调查不是现状——
它们如果还在 `reverse/findings/`，只能按具体主题查，并以 `README.md` / `VERSION.md` 为准。

| 文档 | 内容 |
|---|---|
| [architecture.md](architecture.md) | 线程模型、注入边界、模块职责、对局状态机 |
| [STRUCTURE.md](STRUCTURE.md) | 目录职责、路径契约（`tools/paths.py`） |
| [BUILD-CLEAN.md](BUILD-CLEAN.md) | 拼装原理、`check` 项 |
| [testing.md](testing.md) | 门禁、开发循环、闪退分诊、设备回归清单 |
| [PITFALLS.md](PITFALLS.md) | 真实踩坑（改动前必读） |
| [KBM-PORT.md](KBM-PORT.md) | 键鼠输入移植与现状 |
| [BR-INFIL-PORT.md](BR-INFIL-PORT.md) | 战区进场移植 |
| [PERF-CMODULE.md](PERF-CMODULE.md) / [PERF-LEVERS.md](PERF-LEVERS.md) / [GPU-PASSES.md](GPU-PASSES.md) | 性能证据与可动层 |
| [foreign/20261217-DIFF.md](foreign/20261217-DIFF.md) | 最新上游对照（旧对照已清） |
| [LAN-NEXT.md](LAN-NEXT.md) | 局域网联机本轮修复总结、未决问题与下一步（2026-12-18） |
| [UI-COMPONENTS.md](UI-COMPONENTS.md) | WZM 内置 UI 组件只读调研：可构造的 LUI 原语、原生菜单对象与换皮结论 |
| [decisions/](decisions/) | 设计决定与理由（ADR） |

不在 `docs/` 里的：**逆向证据**在 `reverse/findings/`（每条标 `static` / `runtime` / `hypothesis`）；
**未整理的原始材料**在 `reverse/crashes/`、`reverse/engine/`、`reverse/data/`。

## 约定

1. 逆向结论必须标 `static` / `runtime` / `hypothesis`，`hypothesis` 不许进正式逻辑。
2. 文档只写「为什么」和「怎么验证」；旧流水账只留在 `CHANGELOG.md`。
3. 新增文档先进本索引；能并入现有文档的别新建。
