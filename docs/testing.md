# 测试与验收

## 1. 离线门禁（每次改动必做）

```bash
python tools/check.py             # 全部：拼装校验 + Lua 契约 + ABI + split 缓存 + Python 单测
python tools/check.py --quick     # 只跑拼装校验（约 1 秒，改一行 Lua 时的快回路）
```

必须 `RESULT PASS`。各项抓什么：

| 检查 | 抓什么 |
|---|---|
| 拼装校验（`clean_base check`） | 基线身份、JS/Lua 语法、受控区域还原、幂等、页面/引导体单次嵌入、labfix/fps 守卫、泵闸门计数、标记块配对 |
| Lua 契约（`tests/lua/test_contract.py`） | Lua 编译失败；我们读了却没人 rawset 的 `_G` 符号（写入方 = 基线 harness + `src/js` + `src/lua`） |
| ABI（`tests/abi/verify_offsets.py`） | libgame 哈希变了、偏移不对齐、`sig` 首字不匹配、`.bss` 数据符号被当成文件字节 |
| split 缓存 | `unpacked/splits/.base` 与 `abi/baseline.json` 不一致（出包会混进别的底包） |
| Python 单测 | `tests/python/` 全套 unittest（拼装纯函数、合同、JS 行为；不读 2.1 GB 包） |

## 1.1 开发循环（选对循环，别每次都出包）

| 改了什么 | 命令 | 耗时 |
|---|---|---|
| Lua（菜单 / 状态机 / 人机 / 规则 / 配装） | `python tools/dev.py run` | 约 1 分钟 |
| JS 块（`src/js/*.js`） | `python tools/pack.py --splits-only` + `python tools/dev.py install` | 约 3 分钟 |
| 启动页（`src/web/index.html`） | `python tools/clean_base.py page` + `pack.py --splits-only` + `install` | 约 3 分钟 |
| 对外出包 | `python tools/pack.py <ver> --release` | 约 1 分钟 |

热更原理：harness 启动时读 `media/dev_body.lua` / `dev_page.lua`，存在就替代内联源码；
`state.json` 的 `dev` 字段显示是否生效。发布包不带这两个文件，走的是同一条内联路径。

## 1.2 闪退

```bash
python tools/crash.py                 # 报告写到 reverse/crashes/reports/<时间>.md
python tools/crash.py addr 0x25f67a0  # 离线：地址属于哪个函数、引用哪些字符串
```

报告内容：崩溃时间与信号、故障地址、符号化调用栈（函数起点 + 函数内偏移 + 引用字符串）、
引擎错误现场（`crash-ctx.json`：错误文本、调用者、引擎栈、崩前 24 条事件）、
`state.json`、按进程分组的事件、原始 tombstone。崩溃时间早于当前进程会直接标明。

第三方玩家的日志（设置 → 高级 → 导出日志，`Download/WZM-logs.txt`）丢进
`reverse/crashes/logs/<ver>/`，和别人给的 tombstone 一起当证据留存。

## 2. 设备回归（必须由人确认，AI 不要自己装包）

| # | 项 | 判定 |
|---|---|---|
| 1 | 冷启动进大厅 | 90 s 内出主菜单 |
| 2 | 多人图各开一局 | 能进图、能开火、能退出 |
| 3 | 重生岛 / 佛丹斯克 | 能进图；未下载给提示不卡死 |
| 4 | BR 配方 | 局内规则与所选配方一致（人数、护甲、雷达） |
| 5 | 改配装 → 进图 → 回大厅 | 局内配装与设置一致，回大厅不闪退 |
| 6 | 改画质 → 重启 | 设置还在（含渲染倍率） |
| 7 | 连续游玩 30 分钟 | 不闪退、不卡死 |
| 8 | 中途退出 → 再开一局 | 能回大厅，无残留「正在寻找 N 名玩家」 |
| 9 | 起图失败一次 | 回到 idle，按钮可再点，不会连开两局 |
| 10 | 平板（4:3 / 16:10）打开「本地对局」+「高级选项」 | 整页落在屏内，左右不出屏；同机型手机上显示与基准版一致 |
| 11 | 经典地图装好 → 重进游戏 | 仍显示「已安装」，并出现在多人地图列表 |
| 12 | 局域网（可选） | 两台设备：一台开主机，另一台能加入 |

## 3. 性能测量方法（不要凭感觉说「更快了」）

固定机型、固定画质、固定场景，对比同一段 3 分钟录像：

- 帧时间：平均、P95、最大；jank（>33.4 ms）次数；
- CPU：WZM_Main / Present / RenderThread 三条线程的占用；
- 内存：RSS 峰值；
- 崩溃：进程存活时长。

采样口：`state.json`（媒体目录）、`cmd.json` 命令通道（进程 ≥120 s 且属性变化才触发）。
没有对照数据的「优化」不要写进 CHANGELOG。

## 4. 记录

- 每次出包：`CHANGELOG.md` 写「改了什么、为什么、怎么验证的」；`pack.py` 会写 `<ver>.apks.manifest.json`
  （harness sha256、块清单、每个 split 的 CRC —— 容器整包 sha 会随文件 mtime 变，条目 CRC 才是内容判据）。
- 每次崩溃：先 `python tools/crash.py`；确认的结论写进 `reverse/crashes/` 或 `reverse/findings/`，
  可复现的坑回写 `docs/PITFALLS.md`。
