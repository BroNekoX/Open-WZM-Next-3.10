# AGENTS.md · 给后续 AI / 开发者的强制规则

## 0. 先看什么（避免被旧文喂偏）

默认只读：本文件 → `README.md` → `docs/STRUCTURE.md` → `docs/testing.md` → `docs/PITFALLS.md` → 与任务相关的 `src/` 文件。
`CHANGELOG.md`、`reverse/`、`archive/`、`unpacked/reference/` 默认**不要通读**；需要时按主题/路径查，并以 `README.md`、`VERSION.md`、当前源码为准。旧调查里的「仍坏/待办」只代表当时。


改这个项目之前，先读完本文件。违反这里的任何一条，改动一律视为无效。

## 1. 这个项目是什么

《使命召唤：战区手游》3.10 国内版的离线改造包。载体是官方 `.apks`，**只改两个文件**：

| 改什么 | 在哪 | 谁生成 |
|---|---|---|
| harness（实际是 JS 文本） | `arm.apk` → `lib/arm64-v8a/liblab.startup.so` | `tools/clean_base.py lua`（受控拼装 + 重签） |
| 启动页 | `base.apk` → `assets/bootstrap/index.html` | `tools/clean_base.py page`（替换 + 重签） |

`asset / en / xx` 与 `base.apk` 其它条目逐字节搬运。基线 harness 自带 CModule 闸门，
它门控 libgame 的 `lua_pcall`（`+0x47ded18`），把引导体推进 UI Lua VM，并把页面注册成引擎菜单。
稳态只调 VM 里已编译的 `__labPump`，不重推源码。

> 历史包袱：`archive/build-line/`（模板线：`build.py` / `validate.py` / `lab_startup.template.js`）
> **不进发布包**，`clean_base` 从不读它。往那里写可交付代码 = 白改（2026-12-12 踩过一次）。

## 2. 绝对禁止

1. **不要手改生成物。** `unpacked/splits/*.apk`、`unpacked/harness/*.js`、`work/tmp/*` 都是产物，改了会被下一次构建覆盖，也会被 `tools/check.py` 判失败。
2. **不要直接改基线 harness 里的 Lua 字面量。** `const defaultLua` / `const LAB_PAGE_LUA` 由 `assemble_harness` 填，手工同步必分叉。
3. **不要改 `ref/`。** 只读素材（`libgame.so`、`openwzm` 分析表、第三方包）。需要新素材就新加文件。
4. **不要删玩家数据、不要删 `dist/` 里的包。** 删除或覆盖必须由人明确要求。
5. **不要在没有要求时安装 APK 或重启游戏。** 设备可能正在被人测试。
6. **不要用「防御性包装」掩盖问题。** 不允许为了绕过报错而到处 try/catch、加重试闸门、
   加「校验不过就降级」的分支。错了就修根因。
7. **不要一次改多处。** 一次一处，构建、校验、说明清楚，再改下一处。
8. **不要把模板线的产物当输入。** `archive/build-line/lab_startup.template.js` 与
   `work/build/dNN/*` 是另一条历史线的快照，和发布包无关。

## 3. 命令

```bash
# 门禁（每次改完必跑；FAIL 不许出包）
python tools/check.py                  # 全部：拼装校验 + Lua 契约 + ABI + 单测
python tools/check.py --quick          # 只跑拼装校验（约 1 秒）

# 开发循环：只改 Lua -> 热更，约 1 分钟一轮，不用重装
python tools/dev.py run

# 出包
python tools/pack.py --splits-only                        # 只重建 unpacked/splits/arm.apk（装机用）
python tools/dev.py install                               # 覆盖安装（保留数据）
python tools/pack.py v6.0.0-Beta3 --release               # 对外包 -> dist/release/v6.0.0-Beta3/

# 闪退 / 设备
python tools/crash.py                  # 分诊报告 -> reverse/crashes/reports/
python tools/lab.py status             # 设备状态
```

- 基线包只认 `abi/baseline.json`，不要从 `dist/` 里挑「最新」。
- 热更只覆盖 Lua（`dev_body.lua` / `dev_page.lua`）；JS 块改动必须走 `--splits-only` + 安装。
- 出包回归前先 `python tools/dev.py clean`（否则设备读的是热更文件，不是内联源码）。
- 校验失败 = 改动无效；用「先跑一次 check，确认它是 PASS」来区分自己引入的失败。

## 4. 改哪里

| 想改的东西 | 改这个文件 |
|---|---|
| 菜单、页面、按钮、选项 | `src/lua/lab_page.lua`（+ `src/lua/part_*.lua` 子页） |
| 启动脚本（core/门/档案/配装/页面/开局/大厅/泵） | `src/lua/boot_*.lua` 八段（`boot_core.lua` 必须第一），构建时按 `BOOT_PARTS` 拼成一个 chunk |
| 原生 hook、泵分派里的 JS 逻辑、经典地图安装器、帧率/画质注入、战区导演 | `src/js/*.js`（拼成 `/* GENERATED:<name> */` 块） |
| CModule 的 C 源码 | `src/native/cmodule/*.c`，JS 里只留 `/*__C_INCLUDE__:x.c__*/` 标记，构建期内联 |
| 新增一个 JS 块 | `tools/clean_base.py` 的 `splice_js()` + 锚点；再在 `check_assembled` 的允许集合里登记 |
| 启动页 | `src/web/index.html` |
| CModule / NDK 原生代码 | `src/native/`（见该目录 README；落地方式仍是 GENERATED 块） |
| 偏移、原型、库哈希 | `abi/3.10-cn.json`（人类说明写 `reverse/findings/`） |
| 逆向结论 | `reverse/findings/`，必须标证据等级 |
| 路径 / 目录 | `tools/paths.py`（唯一的路径契约） |

改完必须跑 `python tools/check.py`；JS 块改动还要 `python tools/pack.py --splits-only` 让 Lua 与块重新拼进 harness，绝不手工同步。

## 5. 逆向结论必须标证据

每条偏移/原型/行为结论写清楚来源，只有三种：

- `static`：capstone / 反汇编确认；
- `runtime`：设备上现场验证过（说明怎么验证的）；
- `hypothesis`：推断，未验证 —— **这种不许写进正式逻辑**，只能写进文档待办。

新增/修改偏移时同步更新 `abi/3.10-cn.json`，能固定首字就固定 `sig`，校验器会核对。

## 6. 交付前检查表

- [ ] `python tools/check.py` → `RESULT PASS`
- [ ] 改动只涉及一个逻辑点，并在 `CHANGELOG.md` 写清楚「为什么」
- [ ] 若改了偏移或原型，`abi/3.10-cn.json` 已更新且有证据
- [ ] 若涉及设备行为，写清楚需要人怎么验证（不要自己偷偷装包）
- [ ] 新增的 `_G` 符号先 `rawset` 后使用（`tests/lua/test_contract.py` 会抓）
- [ ] 没有把可交付代码写进 `archive/` 或 `ref/`

## 6b. 注释规则

代码注释只写三样：**为什么这么写**、**证据等级与出处**（`static`/`runtime`/行号）、**不能改的硬约束**。
变更史（`d176：`、`v4.1 本来…`、`以前…`）、调试流水、对上一版行为的追述，一律写进 `CHANGELOG.md`。
判据：删掉这行注释，后来的人会不会改错？会 → 留；只是知道得更清楚 → 写文档。

## 7. 给 AI 派任务的模板

```
目标：<一句话>
复现：<怎么看到问题>
允许改：<文件清单>
不许改：<边界>
不变量：<哪些行为必须保持不变>
验证：python tools/check.py 通过 + <人工步骤>
失败回滚：<怎么做>
设备：<允许/不允许>
```

## 8. 已知的高风险位置

详见 `docs/PITFALLS.md`。最容易出事的五类：

1. 大厅重建时动 party（会直接闪退）；
2. 热路径写 `/sdcard`（FUSE 阻塞引擎线程）；
3. 泵里 `busy` 没有复位（泵永久停摆，表现为一直加载）；
4. 把引擎自己的数据再镜像一份写回去（配装互相覆盖）；
5. 往模板线/死代码里写逻辑（不报错、不生效，最难查）。
