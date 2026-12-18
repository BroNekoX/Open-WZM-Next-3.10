# PERF-LEVERS · 哪些层能改、改完能拿到什么

> 只读调研（2026-12-14）。没有装包、没有启动游戏、没有碰设备；本文所有「收益」要么是从既有文档/实测里**抄来的数**，
> 要么写「需真机 A/B」。证据等级按 `AGENTS.md` §5：`static` / `runtime` / `hypothesis`（hypothesis 只出现在本文，不进代码）。

## 0. 一页结论

| 层 | 能不能改 | 最好能拿到 | 代价 | 结论 |
|---|---|---|---|---|
| A `libgame.so` 本体（重编译 C++） | **不能** | — | 项目归零 | 不做 |
| B LuaJIT 运行时（换 JIT / 换 Luau / 5.4） | **不能** | — | 全部 UI Lua 重写 | 不做；只能「少写 Lua」 |
| C 我们注入的原生 C（CModule → NDK `.so`） | 能 | 每次调用省掉 JS 边界 | 中（打包 + 加载 + 校验） | 先把热点搬进来，再谈 clang |
| D harness JS | 只能减工作量，改不了编译方式 | 每拍 10 µs ~ ms 级 | 低 | 只做「少做事」 |
| E Vulkan 层 | 能，**最值钱** | 每帧 0.2–0.6 ms（上游 Mali 口径） | 中高 | 一次一项 + 真机 A/B |
| F CPU / 调度 / 线程 | 部分能 | 抖动与发热，不是帧时间 | 低 | nice 已做；affinity 不做；ADPF 待修 |

一句话：**能「改行为」的只有 C/E/F 的三五个点；A/B/D 要么=换画质档，要么=少做点事。**

## 1. A 层：libgame.so 能不能重新编译（-O2/-O3/LTO/PGO）

| 前提 | 事实 | 证据 |
|---|---|---|
| 有源码吗 | 没有。`.text` 0xec4000–0x550e9c4，**185,959** 个函数（`.eh_frame_hdr` 的 FDE 表） | `static`（`reverse/engine/docs/INVENTORY.md`） |
| 反编译到什么程度 | Ghidra 覆盖 **175,771 / 185,959 = 94.5%**，545 个函数按锚点命名 | `static`（`reverse/engine/README.md`） |
| 第三方静态链 | Havok 2021.1.0-r1（`0x4cd4d7c`）、`OodleLZ_Decompress`（`0x545d7c4`）、LuaJIT 2.1.0-beta3（`0x47d4874`）、OpenSSL 1.1.1n、libcurl（`0x48abcf8/0x48df7a4/0x48abe0c`） | `static`（`ENGINE-MAP.md`、`INVENTORY.md`、`KEY-FUNCTIONS.md`） |
| 资产有工具链吗 | 没有。资源是 XPak + Oodle 压缩的 zone，shader 预编译进 techsets zone，**没有 HLSL/GLSL 源、没有编译入口** | `static`（`reverse/engine/docs/assets-ddl.md`） |
| 完整性校验 | 我们靠 `liblab.original.so` / `liblab.clean.so` 破校验后再打补丁（`PITFALLS.md` §15）；上游另外要处理 `libzgslppm` 保护器 | `static`（`PITFALLS.md`）/ `runtime`（上游注释） |
| 编译器信息 | 符号剥掉、无 DWARF、异常表是编译产物；编译器版本/选项/内联顺序不可知 | `static` |

**结论：不能。「反编译读得懂 ≠ 编得过」。** 94.5% 有函数体，说明「读」够用；「编」还缺类型系统、模板实例化、异常/展开表、
内联汇编、vtable 布局，以及 shader 对应的编译器。就算拼出来，符号与数据段布局全变，`abi/3.10-cn.json` 里 60+ 条偏移
（`lua_pcall 0x47ded18`、`present 0x2e15268`、`dvar 表 0x626ccd8` …）全部作废，所有 hook 一起失效。
收益不是「-O2 快 10%」，风险是「项目归零」——**不做**。

## 2. B 层：LuaJIT 能不能换成更好的编译器

| 事实 | 证据 |
|---|---|
| UI VM 由 `0x1cb2df8` 创建，分配器是引擎侧 `0x1cb1bec`，开 10 个库（base/package/table/string/math/debug/bit/io/os/jit），**无 ffi** | `static`（`lua-vm.md` §3.1、§5.2） |
| LuaJIT 是**静态链进 libgame** 的，还被链接器打散在三段（`0x47c0000–0x4800000`、`0x48d0000`、`0x4a88000`） | `static`（`lua-vm.md` §1） |
| 引擎把 `lua_State` 当自己的结构体用：`G@0x10`、`base@0x20`、`top@0x28`、`stack_last@0x30`、`stack@0x38`、`ci@0x40`、`env@0x48`、`errorJmp@0x50`、`stacksize@0x58`；`G = L+0x60`，一次要 `0xc68` 字节 | `static`（`lua-vm.md` §4、§6.2） |
| `TValue` 是 **8 字节 NaN-box**（PUC 5.1 是 16 字节），类型表里还有 IW 自造的 `xhash`（插在 string 之后） | `static`（§6.1） |
| `lua_pcall 0x47ded18` 最终进 `0x4a881c8` 的 **C 解释器**（`G+0x378` 是 handler 表），不是 `lj_vm.S` | `static`（§0.5、§3.2） |
| 闭包/upvalue/协程：`luaF_newCclosure`（upvalue 从 `+0x30` 起）、`coroutine` 7 个函数 | `static`（§2.2、§5.2） |

**为什么不能换：** 换 VM 不是换一个 `lua_pcall` 实现，而是换 ABI + 换类型系统 + 换错误/协程语义。引擎把 `L->top/base` 直接算栈、
`lua_pcall` 里还把 `G+0x171` 的 nibble 存/恢复；任何上游 Lua（LuaJIT 新版本、Luau、Lua 5.4）都不会满足这套布局，
而且 VM 里跑的不只是我们的引导体，还有游戏自己的前端脚本。**换掉 = 要求那些脚本不改也能跑，做不到。**

能做的（把「换编译器」降级成「少给解释器活」）：

1. 每拍逻辑搬出 Lua —— 我们已经是这个形态：稳态只调 VM 里已编译的 `__labPump`，不重推源码 `[static: docs/architecture.md]`；
2. 减少每拍分配、字符串拼接、表构造；日志只在值变化时写（`PERF-AUDIT §2` 已做过一次）`[static]`；
3. 不在 `lua_pcall` 返回路径里跑 Lua（已改原生门控，回不去）`[static]`；
4. 反过来**用** VM 的能力：`jit.util.funcinfo/funck` 反查 `"#x…"` dvar 真名 `[hypothesis: 我们的 VM 是否带 jit.util 未验]`。

**结论：不能换。** 能拿到的只有「少写 Lua、把热路径搬到 CModule/原生、减少每拍分配与字符串拼接」。

## 3. C 层：CModule 能不能开高优化，要不要上 NDK

| 事实 | 证据 |
|---|---|
| Frida 的 CModule 用内置 TinyCC 编译，基本无优化（无寄存器分配、无内联） | `static`（Frida 实现；本机未复现编译产物） |
| CModule 的**数据段只读** → 所有可变状态必须放 JS 分配的 cell（我们 `perf_stats.c` / 上游全部 CModule 都这么做） | `static`（`docs/PERF-CMODULE.md` §5） |
| 本机有 NDK `29.0.14206865`：`clang.exe` 在 `toolchains/llvm/prebuilt/windows-x86_64/bin`，另有 `shader-tools`（`glslc`/`spirv-*`） | `static`（本机路径实测） |
| 出 `.so` 只是第一步：产物要进 `arm.apk` 的 `lib/arm64-v8a`（新增条目 → 重签 → 安装时按 lib 清单落地 → 体积与加载失败路径），再由 harness 侧 `dlopen`；`liblab.startup.so` 是 JS 文本，没有现成的 C 加载器 | `static`（`clean_base.py` 只拼 JS 文本） |

**判断标准：先回答「我们的 C 是不是热点」，用三个数。**

| 问题 | 怎么量 | 阈值（本项目的建议） |
|---|---|---|
| 每秒进入多少次？ | 钩子点自带计数（present 数、`brd_srv_get`、`stat` 单元） | **< 1e4/s 不必考虑编译器** |
| 单次回调做多少事？ | 看 C 源码：只比指针/读写字段 vs 有循环/计算 | 我们现在**全部**是前者 → clang 收益 ≈ 0 |
| C 自身占多少帧时间？ | simpleperf / 采样（需真机） | **< 5% 不动** |

当前每帧 / 每 client 级别的钩子清单（这就是「热点」的全集）：

| 点 | 谁 | 语言 | 频率 |
|---|---|---|---|
| `0x47ded18` `lua_pcall` 门 | 基线 | C（`replaceFast` + CModule） | 每 pcall（大厅 ~1160/s）`[runtime]` |
| `0x259afc4/0x259b634/0x259ba18` 池 | 基线 | C | 每次分配/释放 |
| 48 个字符串访问点 | 基线 | arm64 stub → CModule | 每次字符串访问 |
| `0x40789c0` 每 client 每帧 | 基线 / 战区导演 | C | 每 client 每服务器帧 |
| `0x209f6f0` 每帧（改目标帧率 + `x19`） | `labfps` | **JS** | 1/帧 |
| `vkQueuePresentKHR` | 基线（`labHookPresent`） | **JS** | 1/帧 |
| `0x4070928` bot think | 基线 | **JS** | 每 bot 每帧 —— **唯一真正热的 JS 监听** `[static: PERF-AUDIT §3]` |
| `0x209f6f0` 帧计数（半速 parity） | `labgpu` | C | 1/帧 |
| `vkCmd*` 包装（合批 / 去重 / 丢 breadcrumb / 半速） | `labgpu` | C | 每条命令 |

**结论：现在没有任何一段 C 值得上 clang。** 它们都在「比指针、比时钟、读写几个字段」。顺序是：
**先把每帧 JS/hook 搬进 C（CModule 已够用）→ 用 profile 证明 C 自身占比 > 5% → 再谈 clang -O2 与打包 `.so`。**

## 4. D 层：JS（harness 跑在 Frida 的 JS 引擎里）能不能 AOT/编译优化

- 脚本侧没有 AOT / 预编译入口；Frida 的 JS 运行时没有可用的 JIT（版本未核 = `hypothesis`）。
- 能做的只有三件：**降频**、**把回调里的工作搬进 C**、**热路径纪律**。

| 手段 | 我们的现状 | 证据 |
|---|---|---|
| 降频 | 设置 tick 600 ms、泵 ~0.4 s；上游是 200 ms 菜单 tick + 500 ms dvar + 1.5 s 注入 —— 频率本身是成本 | `static`（`settings_runtime.js` / `architecture.md`） |
| 搬进 C | `lua_pcall` 门从「JS 侧 1160 次/秒」降到「~2.5 次/秒」 | `runtime`（`PERF-AUDIT §4.2`） |
| 热路径纪律 | 不分配、不格式化、不 `JSON.stringify`、不在回调里写 `/sdcard`（`PITFALLS` §2/§3） | `static` |

可量化的反例：上游 2026-12-07 记录「每 1.5 s 把 helper 脚本重编译一次，10–30 ms，最高 115 ms」，改成编译一次缓存后消失
`[runtime, 上游]`。我们早就是「只调 `__labPump`」的形态，这条红利已经吃掉。

## 5. E 层：Vulkan 能做什么、不能做什么

**可行性依据（这条决定一切）：** 引擎除 6 个基础入口（`vkCreateInstance`/`vkGetInstanceProcAddr`/`vkGetDeviceProcAddr`/
`vkEnumerateInstance*`）用 `dlsym` 外，**其余 178 项全部经 `vkGetInstanceProcAddr` 解析**，分发表在 `.bss` 连续 184 项
（`0xdd60fc8`–`0xdd61580`）`[static: renderer.md §1.1]`。所以 hook `vkGetInstanceProcAddr`/`vkGetDeviceProcAddr` 一处，
就能替换引擎拿到的**所有** `vkCmd*` / `vkQueuePresentKHR` / `vkCreateSwapchainKHR`。

我们已有的两个监听器（`oldmap_clamp.js` 只观察、`gpu_batch.js` 会改返回值）和潜在的新块会在同一地址上**链式**共存 ——
Frida 允许多监听器，但**任何一块都不能假设自己是唯一一个**，也不能把「拿到的返回值等于我上次给的值」当作事实 `[static]`。

| 项 | 收益来源 | 风险 | 需真机 A/B | 现状 |
|---|---|---|---|---|
| 绘制合并 | 上游 Mali 上一帧 ~1300 次 indirect draw、`drawCount=1`，其中 ~730 次紧接上一次 → 每次省一次驱动提交 `[runtime, 上游]` | 顺序敏感（未登记的 `vkCmd*` 必须 flush 或关合并）；读 `gl_DrawID`/`gl_BaseInstance` 的管线合了会画错（Mali 上武器消失）`[runtime, 上游]` | **要** | `src/js/gpu_batch.js` 已接入默认开；另加**同图形管线重复绑定去重**（no-op 跳过，不 flush 待合并 draw）`[runtime 待 A/B]` |
| 半速计算 | class 1（moment shadow map 更新链）上游 −0.40 ms/帧 `[runtime, 上游]` | 收敛慢一半；class 2（light sensor / lightgrid）在**同一颗 Adreno 660** 上整屏洋红 + 高光过曝 `[runtime, 上游, Galaxy S21]` → 永久禁用 | **要**（我们的 GPU 与上游不同） | 同上，默认只有 class 1 |
| breadcrumb 丢弃 | 每帧 ~277 次 `vkCmdFillBuffer`（只为崩溃诊断），上游交错 A/B −0.36/−0.57 ms/帧 `[runtime, 上游]` | 崩溃现场少 GPU 标记，诊断价值下降；Adreno 上量级未知 | **要** | 同上 |
| pipeline cache 持久化确认 | **已经在落盘**：`files/shadercache/pipeline_cache.psob` 129 MB，当日 mtime 仍在更新 `[runtime]` | 无 | 不需要 | **不用做**（旧文档建议写层，已过时） |
| present 计时 | 不产生性能；产出「GPU-bound 还是 CPU-bound」 | 每帧几次 `clock_gettime`，可忽略 | 不需要 | `perf_stats` 已采 present 间隔；**GPU 时间拿不到**（Swappy stats 没有消费者） |
| present mode / swap interval | 低延迟或省电 | 引擎按 FIFO 假设组织 semaphore/fence，改错 = 卡死/撕裂 | **要** | 引擎走 `vkQueuePresentKHR` 直连、`renderer+0x39f` bit3 = 0 `[runtime, 大厅]` → `SwappyVk_setSwapIntervalNS` 一次都不会被消费，**改它无效** `[static + runtime]` |

两条边界要写死：

1. **改不了引擎自己的 shader**：预编译 SPIR-V 在 zone 里，没有源、没有编译入口 `[static: assets-ddl.md]`；
2. **但可以插入我们自己的 pass**：上游 framegen 就是自带 compute SPIR-V、给 swapchain 加 `TRANSFER_SRC/DST` 并多要一张图
   `[static: bundle js:2252-2578]`，本机 NDK 也带 `glslc`/`spirv-*` `[static]`。技术可行 ≠ 值得先做：它是「假帧」，不改真实帧时间。

## 6. F 层：后端（CPU）

| 手段 | 能不能 / 现状 | 证据 | 结论 |
|---|---|---|---|
| 线程 nice | **已做**：游戏主线程 −10，权限不够记实际值 | `static`（`src/js/threads.js`）；上游 `[perf] prio` 同策略 | 保留 |
| affinity（绑大核） | **不做**：全锁 4 大核实测「帧率抖 30–45、功耗只有 3–4 W」；现网主线程 `Cpus_allowed_list` 是 0-6，本来没被绑 | `runtime`（我们自己的 d79c 记录，`baseline.js` 头注释） | 不做（**已实测有害**） |
| ADPF | 会话建不起来：`createSession` 返回 NULL，原因码 **−3** | `runtime`（`PERF-CMODULE` §9） | 默认关；先只传 `gettid()` 单线程试一次 |
| 每 client/每帧 Frida hook 搬 C | **大部分已完成**（`0x40789c0`、池、48 个字符串点、`lua_pcall`） | `static`（`PERF-AUDIT §3`） | 只剩 `0x4070928`（基线，需 `harness_patches` REVIEWED 流程） |
| 字符串池 | 上游给 Lab 池加 **free bitmap**（first-fit walk → 一次跳 64 个已用单位）；64 bots 时服务器线程近一半时间在走表 | `runtime`（上游采样） | 已落地：`src/js/pool_fast.js`（GENERATED:labpool），默认开，`labGpu.json` 的 `pool=0` 关；收益待真机 A/B |
| bots 逻辑开销 | 上游 CPU 拆分：**服务器线程 ~92% 一个核**，2 个 job worker 各 ~39% | `runtime`（上游） | 瓶颈不在 worker；真杠杆是**减 bots 数**（配置层） |

## 7. 排序：收益 / 风险 / 工作量

| # | 手段 | 同画质下的收益 | 风险 | 工作量 | 类别 |
|---|---|---|---|---|---|
| 1 | breadcrumb 丢弃 | 0.2–0.6 ms/帧（上游 Mali） | 中（诊断信息变少） | 小（已移植） | 真改行为 |
| 2 | 半速 class 1 | 0.4 ms/帧（上游 Mali） | 中（画质收敛速度） | 小（已移植） | 真改行为 |
| 3 | 绘制合并 | 未知（上游**从未真合过**） | 中高（顺序/管线） | 小（已移植） | 真改行为 |
| 4 | 字符串池 bitmap | 大（64 bots 的服务器速度，量级证据） | 低 | 中（在写） | 真改行为 |
| 5 | `0x4070928` 搬 C | 小（µs/帧级） | 低 | 中（基线 REVIEWED） | 工程层 |
| 6 | ADPF 修好 | 0（改调度，不改帧内容） | 低 | 小 | 工程层 |
| 7 | 帧率上限 / 热守卫 | 间接（防降频、防烫手） | 低 | 已有 | 配置层 |
| 8 | renderPct / AA / 阴影 / AO / 反射 / 分辨率 | 大，**但是画质换来的** | 低（观感） | 0 | 配置层（糊弄） |
| 9 | present mode A/B | 未知 | 中 | 小 | 真改行为 |
| 10 | 重编译引擎、换 Lua、affinity、关 prepass、硬改 GPU 白名单 | — | — | — | **不做** |

**「configuration-layer 糊弄」的判据**：只动引擎已有的旋钮（分辨率、AA、阴影、AO、反射、fps 上限、热守卫）——帧时间下降是
**换画质换来的**，同一画质下没省一纳秒；dvar 直写只是把这些旋钮换了个入口。

**「真改行为」的判据**：同画质、同分辨率下减少 GPU/CPU 的实际工作（丢诊断命令、半速收敛、合并提交、池表加速），
或者改调度/present 语义。**已落进包里的**：`lua_pcall` 原生门控、导演日志不写 FUSE、Vulkan 合批 / 丢 breadcrumb / 半速 class 1、同图形管线重复绑定去重、字符串池位图分配器、回大厅等待短路径`[static]`。

## 8. 本轮发现的文档不一致

| # | 现有说法 | 实际 | 处理 |
|---|---|---|---|
| 1 | `reverse/优化性能.md` 写第三方静态链含 **BoringSSL** | 二进制里是 **OpenSSL 1.1.1n**（`INVENTORY.md` §第 95 行） | 以 INVENTORY 为准 |
| 2 | `优化性能.md` P0-2 建议「写 Vulkan 层做 pipeline cache 持久化」 | 已证实在落盘（129 MB，当日 mtime） | 该建议作废（`PERF-AUDIT` 已写，旧文档没回填） |
| 3 | `PERF-AUDIT` 写「105 项 Python 单测」 | 本轮开始时跑是 **142** 项；gpu_batch/pool_fast/等待短路径/管线去重落地后是 **161** 项 | 数字过期 |
| 4 | `PERF-AUDIT` §4.3「不要去 hook `0x188a710`」 | 上游 202612132246 **就是** hook `0x188a710` 改返回值（`js:984-1012`） | 两者不矛盾（我们走引擎预设 + 重建交换链），但要写明「二选一，不能同时装」 |
| 5 | `engine-patch-audit` 写「发布路径上每帧只有一个钩子（present）」 | 现在还有 `0x209f6f0`（`labfps`，JS，每帧；`labgpu` 另有同址 C 帧计数）、per-client `0x40789c0`（C）、可选 present C 采样；`0x29afb6c` 已去掉（2026-12-14） | 钩子清单已过时 |
| 6 | `FPS-CAP.md` 说这些偏移「未在设备上跑过 = hypothesis」 | `fps_cap.js`/`PERF-CMODULE` 按 **runtime（真机生效）** 引用同一地址 | 证据等级两份文档不一致，应统一为 runtime |
| 7 | `gfx-mod.md` §7 结论「不要抄帧生成」 | 新 build 的 framegen 已改成**自研 compute**（不再是 `libmyfg.so` + `libVkLayer_swapchain_rotate.so`） | 旧结论按新 build 更新 |
| 8 | `PERF-AUDIT` 把阴影/AO/反射列为「已经是设置项」 | `settings_runtime.js` 的 `tick()` 在 `labInMatch` 时**直接 return**（对局中暂停写 dvar） | 文档需写明「对局内改画质不生效」 |
