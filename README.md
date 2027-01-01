# WZM 3.10 Next · 离线魔改工程

《使命召唤：战区手游》3.10 国内版（`com.activision.callofduty.wzm310x`）的离线/单机改造包：
本地大逃杀与多人对局、人机、画质与规则设置、经典地图、局域网联机、战斗增益。

- **当前版本：v7.1.0（71010）** · [版本定义](src/version.txt) · [Recomp 202701010023 清单](updates/nexter/foreign/version.json) · [Nexter 签名更新清单](updates/nexter/version.json) · [使用和发布说明](docs/NEXTER-UPDATE.md)。旧版 Lua 在线更新已停用。公开源码不含游戏基线、APK 或私有签名材料。公开打包工具从环境变量 `WZM_KEYSTORE_PASSWORD` 读取本机签名口令。
- **动手前必读**：[`AGENTS.md`](AGENTS.md)（强制规则）→ [`docs/STRUCTURE.md`](docs/STRUCTURE.md)（目录职责）→ [`docs/BUILD-CLEAN.md`](docs/BUILD-CLEAN.md)（拼装原理）

## 1. 三条命令

```bash
python tools/check.py                      # 门禁：必须 RESULT PASS，失败不许出包
python tools/pack.py v6.7                  # 出包 -> dist/internal/v6.7.apks
python tools/pack.py --splits-only          # 仅更新本机分包，不发布
python tools/dev.py run                    # Lua 热更（约 1 分钟，不重装、不出包）
```

## 2. 工作原理

载体是官方 `.apks`（5 个 split：`base / arm / asset / en / xx`）。**只有两个文件会被改**：

| 改什么 | 在哪 | 怎么改 |
|---|---|---|
| harness（其实是 JS 文本） | `arm.apk` → `lib/arm64-v8a/liblab.startup.so` | 基线 harness 里做四种**受控**改动（见 §3） |
| 启动页 | `base.apk` → `assets/bootstrap/index.html` | 用 `src/web/index.html` 替换后重签 |

`asset / en / xx` 以及 `base.apk` 的其它条目逐字节搬运，所以能覆盖安装、保留玩家数据。

基线 harness（从 `abi/baseline.json` 指向的包里的 arm split 解出来）自带 CModule 闸门：
它门控 libgame 的 `lua_pcall`（`+0x47ded18`），把 UI 引导体推进引擎的 Lua VM，并注册菜单。
稳态只调 VM 里已经编译好的 `__labPump`，不再反复推源码。

**受控改动只有四处**（`tools/clean_base.py` 的 `assemble_harness`，纯函数，check 与出包共用）：

1. `const defaultLua="…"` —— 引导体（`src/lua/lab_boot.lua`）；
2. `const LAB_PAGE_LUA="…"` —— 页面（`src/lua/lab_page.lua` + 五个 `part_*.lua` 拼接）；
3. GFX 白名单追加 —— 设置页要存的键（数值 `k` + 字符串序号 `i_k`）；
4. `/* GENERATED:<name>:begin|end */` 标记块 —— `src/js/*.js` 拼进泵的消息分派。

除这四处，产物与基线 harness **逐字节一致**（`check` 的「受控区域还原」项就是证明它）。

## 3. 目录

```
wzm/
├── AGENTS.md               给 AI / 开发者的强制规则（改代码前必读）
├── README.md               本文件
├── VERSION.md              当前版本、所有包的位置、怎么打一个
├── CHANGELOG.md            每次改动「改了什么、为什么、怎么验证的」
├── src/                    唯一可编辑源
│   ├── lua/                引导体（状态机）+ 页面（菜单）
│   ├── js/                 拼进 harness 的 GENERATED 块（原生 hook / 修改器）
│   ├── web/                启动页 index.html
│   └── native/             CModule 的 C 源码与 ABI 记录（11 段已接入，见该目录 README）
├── tools/                  可执行工具（见 tools/README.md；第三方二进制在 tools/bin/）
├── tests/                  离线检查：Lua 契约、ABI 偏移、clean_base 纯函数单测
├── abi/                    机器契约：3.10-cn.json（偏移/原型），baseline.json（打包基线指针）
├── dist/                   成品包：release/（对外）、internal/（迭代）、keys/（签名）
├── unpacked/               解包产物：splits/、harness/、baseline-5.0.0-Beta8/、reference/
├── reverse/                逆向成果：findings/、data/、crashes/、tools/、inbox/
├── ref/                    只读素材：libs/（libgame.so 等）、openwzm/（函数边界与交叉引用表）、thirdparty/
├── work/                   可再生产物：tmp/（缓存、dry-run 输出），删了能重建
├── docs/                   工程文档：架构、拼装、踩坑、决策、门禁
└── archive/                历史只读：旧文档、旧版本素材、旧工作台、模板线
```

每个目录的职责与「什么东西不许放这里」见 [`docs/STRUCTURE.md`](docs/STRUCTURE.md)。
路径常量集中在 [`tools/paths.py`](tools/paths.py)：**搬家只改这一个文件**。

## 4. 两个开发循环（选对循环，别每次都出 2.1 GB 的包）

| 改了什么 | 命令 | 耗时 | 怎么生效 |
|---|---|---|---|
| Lua（菜单、状态机、人机、规则、配装） | `python tools/dev.py run` | 约 1 分钟 | 推到 `dev_body.lua` / `dev_page.lua`，重启即生效 |
| JS 块（`src/js/*.js`） | `python tools/pack.py --splits-only` + `python tools/dev.py install` | 约 3 分钟 | 重签 `unpacked/splits/arm.apk` 后覆盖安装 |
| 启动页（`src/web/index.html`） | `python tools/clean_base.py page` + `python tools/pack.py --splits-only` + `install` | 约 3 分钟 | 换 base.apk 里的页面并重签 |
| 对外发布 | `python tools/pack.py <ver> --release` | 约 1 分钟 | 写 `dist/release/<ver>/` |

热更原理：harness 启动时若发现 `/sdcard/Android/media/<pkg>/dev_body.lua` / `dev_page.lua`
存在，就用文件内容代替内联的引导体与页面。发布包不带这两个文件，走的是同一条内联路径。
**出包回归前必须 `python tools/dev.py clean`**，否则测的不是你要发的那个包。

## 5. 校验（`python tools/check.py`，出包前必过）

| 检查 | 抓什么 |
|---|---|
| 拼装校验 | 基线身份、JS/Lua 语法、受控区域还原、幂等、单次嵌入、labfix/fps 守卫、泵闸门计数、块配对 |
| Lua 契约 | Lua 编译失败；我们读了却没人 rawset 的 `_G` 符号（含基线 harness 与 `src/js` 的写入） |
| ABI 偏移 | libgame 换了、偏移没对齐、`sig` 首字不匹配 |
| split 缓存 | `unpacked/splits` 不是从当前基线摊出来的（出包会混底包） |
| Python 单测 | 拼装纯函数的回归（夹具是合成基线，不读 2.1 GB 包） |

## 6. 版本与产物

| 类型 | 位置 | 说明 |
|---|---|---|
| 对外发布 | `dist/release/<ver>/` | 发出去的包，**不要删** |
| 内部迭代 | `dist/internal/<ver>.apks` | 只自己装，不发 |
| 打包基线 | `abi/baseline.json` → `dist/release/v5.0.0-Beta8/…` | **唯一**基线来源，不许按目录名猜「最新」 |
| 装机源 | `unpacked/splits/` | 5 个 split，`arm.apk` 是构建输出；`dev.py install` 用它 |

出包规则：基线只认 `abi/baseline.json`；产物里只有 `liblab.startup.so` 会变；
`base.apk` 只在换过启动页时变；`pack.py` 打完会把产物里的 harness 读回来核对 sha256。

## 7. 逆向资料

- 结论与证据：[`reverse/`](reverse/)（`findings/` 结论、`data/` 表与导出、`crashes/` 崩溃报告、`inbox/` 待归档）
- 机器可读偏移：`abi/3.10-cn.json`（校验器核对），人类说明在 `reverse/findings/`
- **证据等级必须标**：`static`（反汇编确认）/ `runtime`（设备上验证过）/ `hypothesis`（推断，**不许进正式逻辑**）
- 换游戏版本先核对 `ref/libs/libgame.so` 的 sha256，再谈偏移

## 8. 排错

设备没有 root，可用的观察口都在 `/sdcard/Android/media/<pkg>/`：

| 文件 | 用途 |
|---|---|
| `boot.txt` | harness 脚本是否起来 |
| `state.json` | 最后一次桥结果、`booted`、`dev`、`ver`、渲染档位 |
| `cmd.json` → `out.json` | 命令通道（进程 ≥120 s 且 `debug.wzm.cmd` 变化才触发） |
| `crash-ctx.json` | 引擎报错瞬间的现场：错误文本、调用者、引擎栈、最后 24 条事件 |
| `dev_body.lua` / `dev_page.lua` | 开发热更文件；存在就覆盖内联源码，发布包不带 |
| `local-settings.json` | 设置落盘（`i_<key>` 是字符串档的序号） |

闪退先跑 `python tools/crash.py`：它把 tombstone、`crash-ctx.json`、最后 30 条事件和
`state.json` 拼成报告写到 `reverse/crashes/reports/`，并把崩溃地址符号化到函数
（带函数内偏移与引用字符串）。查任意地址：`python tools/crash.py addr 0x25f67a0`。
玩家侧导出日志：设置 → 高级 → 导出日志 → `Download/WZM-logs.txt`（丢进 `reverse/crashes/logs/`）。

常见故障根因见 [`docs/PITFALLS.md`](docs/PITFALLS.md)。

## 9. 回归清单（出包前由人确认）

1. 冷启动 90 s 内进大厅；
2. 多人图各开一局，能进图 / 开火 / 退出；
3. 重生岛、佛丹斯克能进图（未下载给提示，不卡死）；
4. BR 配方生效（人数、护甲、雷达与所选一致）；
5. 改配装 → 进图 → 回大厅，一致且不闪退；
6. 改画质 → 重启，设置还在（含渲染倍率）；
7. 连续游玩 30 分钟不闪退、不卡死；
8. 中途退出再开一局，无残留「正在寻找 N 名玩家」；
9. 起图失败一次后按钮可再点，不会连开两局；
10. 经典地图装好之后重进游戏，仍显示「已安装」并出现在多人地图列表。

## 10. 纪律

1. **一次只改一处**，构建、校验、说明清楚，再改下一处。
2. **不手改生成物**：`unpacked/splits/*.apk`、`unpacked/harness/*.js`、`work/tmp/*` 都是产物。
3. **不镜像引擎自己的数据**（配装就是例子）。
4. **热路径不写 FUSE**（`/sdcard`），日志只在状态变化时写。
5. **不加防御性闸门**：在唯一正确的时机写一次；构建期校验必须有（`tools/check.py`）。
6. **不删玩家数据**；删 `dist/` 里的包、装卸载 APK 都要人明确要求。

---

## 11. 开源说明 / 许可

- 本仓库沿用根目录 `LICENSE` 的 MIT 许可。**不含**游戏本体、APK、`libgame.so`、资源包或签名密钥。
- 2026-12-18 起，当前 v6.8-dev 的源码（`src/` Lua/JS/CModule/启动页）、拼装与校验工具
  （`tools/`）、单测（`tests/`）、ABI（`abi/`）、工程文档（`docs/`）和 `CHANGELOG.md` 已并入。
- 上一代 v4.3 的 README 在 [`docs/README-v4.3.md`](docs/README-v4.3.md)；历史 `work/` 与
  `assets/index_v31.html` 保留作参考。当前 `src/` 的构建入口见 `tools/check.py` / `tools/pack.py`。
- 使用前需要自备合法拥有的 3.10 拆分包与签名输入；请仅作本机离线研究，见原 README 的免责声明。
