# 性能尺子（perf_stats CModule）

`src/js/perf_stats.js` + `src/native/cmodule/perf_stats.c` 是一个**默认关闭**的性能块：
先在真机上量 present 帧时间、dvar/renderer 状态，再决定要不要改。它本身不改画质、不改帧率、
不改分辨率，也不写任何引擎内存。

范围（2026-12-14 收缩）：

1. `present 0x2e15268` 的只读帧时间遥测：进入时间戳、present 间隔、256 条环形缓冲；
   每次 present 顺带采样目标帧率槽、四个 dvar 值、`renderer+0x39f` bit3。
2. 可选的 **ADPF** 性能提示会话（Android 13+，默认关）：把游戏主线程/RenderThread 的实际
   present 工作时长报给系统，让调度器知道「这一帧该跑多久」。

分辨率**不归本块管**：设置页的「渲染倍率」走 `renderPct` -> `labApplyRenderPct`（引擎自己的预设函数
+ 重建交换链），已经能自由调 50~100%。本块不 hook 渲染比例函数、不替换任何返回值。

---

## 1. 证据表

同一份 `ref/libs/libgame.so`（sha256 `1f2ec35caf19b95edcda944754537c2c4876351b7755100af56fe4333e17986f`）。
上游 capstone 复核过的地址直接使用，没有重新猜；证据等级按 `AGENTS.md` §5。

| 地址 | 用途 | 证据 |
|---|---|---|
| `0x2e15268` | present 函数，每条 present 一次 | static（上游 capstone） |
| `0x25f2c8c` | present 入口先取锁：`0x25f2c8c(0x11)` | static（上游 capstone） |
| `0x5657488` | `renderer = *(u64*)(img+0x5657488)` | static（上游 capstone） |
| `+0x39f` bit3 | `renderer` 上是否走 Swappy 的标志 | static（上游 capstone）；只采样这一位 |
| `0x567e3e4` | 目标帧率槽；`fps_cap` 已在写 | static + runtime（`fps_cap` 的设备验证） |
| `0x5667ae8` | dvar 节点：auto swap | static（上游 capstone） |
| `0x5667af0` | dvar 节点：auto pipe | static（上游 capstone） |
| `0x5667af8` | dvar 节点：stats | static（上游 capstone） |
| `0x5667b18` | dvar 节点：manual fps | static（上游 capstone） |
| 节点 `+0x28` / `+0x15` | 当前值 / 类型 | static（上游 capstone） |
| libandroid.so `APerformanceHint_*` | ADPF 会话 | static（Android NDK API 33 公开接口） |
| `/proc/self/task` 线程名 | ADPF 线程集合 | runtime（`src/js/threads.js` 已在真机读过同名线程） |

没有进入本块的旧假设：

- `SwappyCommon +0x400` 的 u64 语义仍是 hypothesis，本块不采样、不依赖它；
- 渲染比例计算器不再 hook（分辨率归 `renderPct`）；
- dvar 值的**类型解释**（`+0x15` 的枚举含义）没有 static 结论，所以 `status()` 同时给出 raw 值和类型字节，
  由使用者在真机对照设置页判断，不在代码里猜。

---

## 2. 内存布局（C 与 JS 必须逐项一致）

`PS_SIZE = 0x4100`：`PS` 头 0x100 字节 + 256 条 × 64 字节。

| PS 偏移 | 字段 | 说明 |
|---|---|---|
| `0x00` | `base` | `libgame.so` 基址，JS 安装时写一次 |
| `0x08` | `presents` | 自 reset 起的 present 数 |
| `0x10` | `last_ns` | 上一条 present 的进入时间戳 |
| `0x18` | `writes` | 环形缓冲累计写入数 |
| `0x20` | `fps_limit` | ADPF 目标用；JS 每 500 ms 写一次 |
| `0x24` | `adpf_on` | 1 = 会话已建立 |
| `0x28` | `adpf_target` | 最近一次目标工作时长（ns） |
| `0x30` | `adpf_session` | `APerformanceHintSession*` |
| `0x38` | `adpf_manager` | `APerformanceHintManager*` |
| `0x40` | `adpf_reports` | 成功的 `reportActualWorkDuration` 次数 |
| `0x48` | `adpf_err` | 最近一次 ADPF 负返回，0 = 无 |
| `0x4c` | `adpf_tids` | 会话线程数 |
| `0x50` | `adpf_last` | 最近一次上报的实际时长（ns） |
| `0x58`..`0x80` | 六个函数指针 | JS 从 `libandroid.so` 解析后写入 |
| `0x100` | `ring[256]` | 每条 64 字节，见下表 |

`PSEntry`：

| 偏移 | 字段 | 说明 |
|---|---|---|
| `0x00` | `seq` | 自 reset 起的序号 |
| `0x08` | `t_ns` | present 进入时的 `CLOCK_MONOTONIC` |
| `0x10` | `dt_ns` | 与上一条 present 的进入间隔（第一条为 0） |
| `0x18` | `fps` | `img+0x567e3e4` 的当前值 |
| `0x1c` | `dv[4]` | auto swap / auto pipe / stats / manual fps 的节点 `+0x28` raw |
| `0x2c` | `dt4[4]` | 同一四个节点的 `+0x15` 类型字节 |
| `0x30` | `sw` | `renderer+0x39f` bit3 |
| `0x31` | `ok` | bit0 renderer / bit1 fps / bit2..5 四个 dvar 可读 |

`ps_read(ctx, i, out)` 的 `i=0` 是**最新**一条；`out` 至少 64 字节。`ps_reset()` 只清环形缓冲和
`presents/writes/last_ns`，保留 `base`、`fps_limit` 和 ADPF 会话。

---

## 3. 用法

装载只定义 `globalThis.labPerf`，不 attach、不起定时器、不查模块。显式打开：

```js
// 只装遥测（present + 环形缓冲 + dvar 快照）
globalThis.labPerf.boot({enable:true});

// 遥测 + ADPF；ADPF 默认关，必须单独给 adpf:true（或 labPerfAdpf===true）
globalThis.labPerf.boot({enable:true, adpf:true});

// 等价写法：先置全局开关再 boot
globalThis.labPerfOn=true;
globalThis.labPerfAdpf=true;
globalThis.labPerf.boot({});
```

`boot()` 的默认返回是 `{ok:false, why:'off'}`。失败原因：`no-frida` / `no-libgame` /
`no-cmodule` / `cmodule-failed` / `cmodule-missing` / `attach-failed` / `no-adpf`。
`no-adpf` 表示请求了 ADPF 但 `libandroid.so` 缺符号或 manager 为空：这时**什么都不装**，
不会降级成「假装 ADPF 已开」。

运行期：

```js
labPerf.status();   // p50/p95/max_us、jank、samples、dvar 快照、renderer.sw、adpf 计数
labPerf.reset();    // 清遥测样本，ADPF 会话继续跑
labPerf.stop();     // 关定时器、关 ADPF、detach present，全部拆掉
```

`status()` 口径：

- `p50_us / p95_us / max_us`：环形缓冲里 present 进入间隔的微秒值（最近 256 条，nearest-rank，与
  `tools/perf.py` 的口径一致，只是单位换成微秒）；
- `jank`：`dt > 1.5 × (1e9 / target_fps)` 的比例（0~1）；`target_fps` 取最新样本的目标帧率槽，
  取不到时退回 p50；`jank_pct` 是同一比例的百分数；
- `samples` 是自 reset 起的 present 总数，`window` 是实际参与统计的样本数（≤256）；
- `dvar` 是 raw 值 + 类型字节，不替使用者解释；
- `renderer.sw` 是 `renderer+0x39f` bit3；`renderer.ok` 表示 renderer 指针非空；
- `adpf` 是 `on/target_ns/reports/err/last_ns/tids/fps_limit`。

---

## 4. ADPF 会话

用的是 Android 13+ 的 `libandroid.so` 公开接口：

```
APerformanceHint_getManager
APerformanceHint_createSession
APerformanceHint_setThreads
APerformanceHint_updateTargetWorkDuration
APerformanceHint_reportActualWorkDuration
APerformanceHint_closeSession
```

实现要点：

- JS 在 boot 时逐个 `getExportByName`，任何一个缺失就返回 `{ok:false, why:'no-adpf'}`；
- 函数指针写进 `PS`（0x58..0x80），C 只通过指针调用，不在 C 里 `extern APerformanceHint_*`；
  这样 ADPF 关掉时 CModule 仍然能正常链接；
- 线程集合：`/proc/self/task` 里 `comm` 命中 `WZM_Main` / `WorkerN` / `Backend` / `RenderThread` 的 tid，
  外加主线程；一个名字都读不到时只用主线程；
- 目标工作时长 = `1e9 / fps_limit`。`fps_limit` 由 JS 每 500 ms 从 `globalThis.labFpsTarget` 写进 `PS`，
  **不读 dvar**、不在 present 热路径读盘；
- 每帧 present `onLeave` 上报实际工作时长（`t1 - t0`，即 present 函数自身耗时）；
- `stop()` 先 `closeSession` 再 detach；`ps_reset()` 不会关会话。

返回码（`adpf_start`）：1 = 新建，0 = 已在跑，-1 参数错，-2 manager 为空，-3 createSession 失败，
-4 setThreads 失败，-5 函数指针不全。`-2/-5` 在 JS 侧转成 `no-adpf`，其余转成 `adpf-failed:<code>`。

---

## 5. 只读边界

- 引擎侧只做 load：renderer、目标帧率槽、四个 dvar 节点；没有一次 `*(engine) = ...`。
- 状态全部在 JS 内存块；CModule 自己的数据段只读，没有可写全局。
- 无锁、无堆分配、无格式化、无 IO；present 热路径只有几次 load、一次 `clock_gettime` 和
  （ADPF 开时）两次函数指针调用。
- 不碰 `renderPct`、不 hook 渲染比例函数、不替换任何引擎返回值。

---

## 6. 设备验证（由主代理做）

1. 接线后 `python tools/check.py` 必须 PASS，再 `python tools/pack.py --splits-only` + 安装；
2. 进一局固定场景，开遥测（`labPerf.boot({enable:true})`），20 s 后取 `labPerf.status()`；
   同一局用 `python tools/perf.py present 20` 取 SurfaceFlinger 的 p50，两个数应在同一量级；
3. 对照设置页：`status().target_fps` 应等于当前 `fps_limit`，`dvar.manual_fps` 的 raw 值/类型
   应随设置页变化（类型字节的含义由人对照，不在代码里断言）；
4. ADPF：`labPerf.boot({enable:true, adpf:true})` 后看日志 `adpf:true`，`status().adpf.reports`
   应持续增长，`target_ns` 应约等于 `1e9/fps_limit`；`stop()` 后不再增长且无崩溃；
5. Android 12 及以下：`boot({enable:true, adpf:true})` 必须返回 `{ok:false, why:'no-adpf'}`，
   不能出现半挂 hook；
6. 退出对局/回大厅各一次，确认没有因为 present hook 或 ADPF close 闪退。

---

## 7. 接线清单（主代理）

### 7.1 `tools/clean_base.py` 三行

常量（放在 `JS_KBM` / `JS_THREADS` 附近）：

```python
JS_PERF = open(os.path.join(ROOT, 'src', 'js', 'perf_stats.js'), encoding='utf-8').read()
```

`splice_js()` 里（建议跟在 `labthr` 后面）：

```python
js, made['labperf'] = splice_js_block(js, 'labperf', JS_ANCHOR_SETTINGS, JS_PERF)
```

`check_assembled()` 的 allowed 集合（`allowed.add('labthr')` 后面）：

```python
allowed.add('labperf')
```

另外 `tests/python/test_kbm.py` 的 `allowed` 集合也要加 `'labperf'`（那是别人的文件，接线时一起改；
否则 `labkbm` 的「块都在 allowed 里」测试会把新块当成未登记）。

### 7.2 ABI 建议（`abi/3.10-cn.json`）

下面只是条目形状；`sig` 由主代理用 capstone 固定首字后补，不在这里编造。

```json
[
  {"name":"present","offset":"0x2e15268","kind":"func","note":"每条 present 一次；入口 0x25f2c8c(0x11) 加锁"},
  {"name":"present_lock","offset":"0x25f2c8c","kind":"func","note":"present 入口锁；参数 0x11"},
  {"name":"renderer_slot","offset":"0x5657488","kind":"data","note":"u64 -> renderer；+0x39f bit3 = Swappy 路径"},
  {"name":"fps_target","offset":"0x567e3e4","kind":"data","note":"目标帧率槽；fps_cap 已在写"},
  {"name":"dvar_auto_swap","offset":"0x5667ae8","kind":"data","note":"dvar 节点；+0x28 值 / +0x15 类型"},
  {"name":"dvar_auto_pipe","offset":"0x5667af0","kind":"data","note":"dvar 节点；+0x28 值 / +0x15 类型"},
  {"name":"dvar_stats","offset":"0x5667af8","kind":"data","note":"dvar 节点；+0x28 值 / +0x15 类型"},
  {"name":"dvar_manual_fps","offset":"0x5667b18","kind":"data","note":"dvar 节点；+0x28 值 / +0x15 类型"}
]
```

### 7.3 设置页（可选，不是本块的一部分）

如果要在设置页加开关：一个「性能采样」布尔项 -> 泵里调 `labPerf.boot({enable:true})`；
ADPF 单独一个「性能提示（Android 13+）」布尔项 -> `boot({enable:true, adpf:true})`。
两项都必须默认关，失败只写日志，不影响其它设置。

---

## 8. 已知限制

- C 源码在 JS 里内嵌了一份；`tests/python/test_perf_stats.py` 逐字节对账，改 C 必须同步重生成 JS 块。
  以后若 clean_base 直接内联 `src/native/cmodule/perf_stats.c`，可以删掉内嵌副本，但这次接线不做。
- 环形缓冲是单生产者/多读者：present 线程写、`status()` 读，没有锁；极端情况下可能读到半条样本，
  统计只按 `dt>0` 过滤，不修正。
- ADPF 的 `reportActualWorkDuration` 只报 present 函数自身耗时，不是整帧 CPU+GPU 时间；
  它的用途是给调度器一个相对信号，不是替代 `tools/perf.py` 的 present 时间戳。
- `ps_reset()` 在 present 线程运行时可能清到写指针，建议在 `stop()` 后或大厅里调用。

## 9. 首次真机结果（2026-12-14，OnePlus 9 / SM8350 / Android 15，大厅）

接线与安装已完成（`GENERATED:labperf` 块进包，harness 813,509 B）：

| 项 | 结果 |
|---|---|
| CModule 编译 | **成功**（`boot({enable:true})` -> `{ok:true,why:'ready'}`，无编译错误） |
| 采样 | 8 s 内 `samples=4678`，环 256 条；p50 **33.24 ms** / p95 **38.43 ms** / max **42.40 ms**（大厅，30 fps 档） |
| 目标帧率槽 | `target_fps=30`（大厅被引擎限到 30，不是 120） |
| Swappy 归属 | `renderer+0x39f bit3 = 0` -> **引擎走 `vkQueuePresentKHR` 直连，不走 SwappyVk** |
| dvar 采样 | 四个槽读到的是**节点指针**（如 787832592），不是节点里的值 —— 见下面第 1 条 |
| ADPF | `boot({enable:true,adpf:true})` -> `{ok:false,why:'adpf-failed: -3'}`（`createSession` 返回空） |

这两条直接改变了后续方向：

1. **dvar 读数要修**：`0x5667ae8` 等四个槽是「节点指针的指针」的第二跳，`+0x28` 才是值。
   现在的实现只读了一跳，所以 `status().dvar` 里是指针。修法：C 里 `p=*(u64*)(img+slot)`，
   `if(!p) 0`，`n=*(u64*)p`，`if(!n) 0`，值 = `*(u32*)(n+0x28)`、类型 = `*(u8*)(n+0x15)`。
2. **swap interval 这条路暂时不用做**：`bit3=0` 意味着 `SwappyVk_setSwapIntervalNS` 一次都不会被调用，
   改它没有意义。真要碰帧节奏，只能先搞清楚「为什么 bit3 是 0」（是 dvar `swappy.disable`，还是
   设备/驱动判定），那是另一件事，未验证前不动。
3. **ADPF 待定位**：符号都解析到了、manager 非空，是 `createSession` 返回 NULL。最可能是传入的 tid
   集合里有已经退出的线程。下一步：只传 `gettid()` 一个线程试一次，再逐步加线程；仍然失败就确认
   是系统策略（部分 ROM 只允许 SurfaceFlinger 相关进程创建会话）。在定位前它保持默认关闭，
   失败只返回一个原因码，不影响其它任何功能。
