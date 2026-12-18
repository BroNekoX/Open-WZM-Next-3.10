# 踩坑记录

> 只记「真实踩过、代价高」的坑。每条都对应一次实际故障。

## 1. 脚本顶层不能引用函数内的变量

**现象**：进游戏停在空场景，没有 UI；桥完全不工作。
**原因**：一行 `if(status===0&&result.startsWith('local-play:started:'))...` 被插到脚本**顶层**
（本该在 `labPumpAt` 里面）。顶层没有 `status` / `result`，ReferenceError 让脚本在
桥初始化之前就停了 —— 钩子只装了一半。
**规则**：往 harness 里加日志/分支，先确认插入点在哪个函数体内；改完 `node --check`
只能保证语法，保证不了作用域。

## 2. 设备上没有 root，怎么看日志

- harness 日志在 `/data/user/0/<pkg>/files/lab310.jsonl`，**非 debuggable 应用读不到**。
- 可用的观察口：媒体目录 `/sdcard/Android/media/<pkg>/`：
  `cmd.json`（命令）→ `out.json`（结果），以及启动标记 `boot.txt`。
- 命令通道要满足：进程启动 ≥120 s，且属性 `debug.wzm.cmd` 的值发生变化才会触发。

## 3. FUSE 写入会卡死引擎

历史教训（见 `archive/docs/crash-forensics-4.1b.md`）：日志/崩溃记录写到 `/sdcard/...`（FUSE）时，
Frida 回调跑在引擎线程上，一次 FUSE 阻塞就是几十秒，随后被判死。
**规则**：热路径只写内部存储；媒体目录只做命令通道；心跳最多在状态变化时写一次。

## 4. 泵不能死在 `busy=true`

`labPumpAt` 里如果先 `busy=true` 再取栈顶，`getTop` 抛异常就会永远卡住，
之后所有泵调用直接返回 —— 表现是「游戏还在跑，但大厅永远停在加载画面」。
**规则**：先取到需要的原生值，再置 busy；finally 里必须复位。

## 5. 不要镜像引擎自己的数据

配装曾整套 mirror 到 JSON 再写回：引擎一份、脚本一份，互相覆盖，
局内配装和存档对不上（「像好几套背包」）。
**规则**：引擎有的数据不要抄。要持久化就存「指针」（当前槽位 / ref），
或者在控制面拦掉重置，而不是事后补数据。

## 6. 大厅重建那一刻不能动 party

`StopGameLobbyAndWakePrivateParty` / `ClearMatchData` / `LeavePublicLobby` 在
菜单重建的同一拍调用会直接闪退。要清状态就等大厅 settled（`top.menu + onTop +
scene renderable`）之后，`menu:Wait(0)` 延一帧执行一次。

## 7. 内嵌 Lua 是单行 JSON 字面量，别把它当插入锚点

基线 harness 里的 `const LAB_PAGE_LUA` / `const defaultLua` 都是**单行 JSON 字符串**：
grep 出来的行号是整行字面量，拿它当插入锚点会把代码插进字符串里（坑 1 就是这么来的）。
正确流程：只改 `src/lua/*.lua`，由 `python tools/clean_base.py lua`（或 `tools/pack.py`）
重新拼装；需要往泵里加逻辑就写 `src/js/*.js` 的 GENERATED 块，并在 `clean_base.splice_js()` 里
用**代码行**当锚点（`JS_ANCHOR_*`）。

## 8. 不要在业务代码里加「校验闸门」

配方写入曾做成三段 + 读回 + 重试，规则项不一致就 `phase=error` 挡住开局 ——
把偶发的数据源延迟放大成「点开始没反应」。正确做法是**在唯一正确的时机写一次**
（party 建好、起图之前），失败就不管它。

**但构建期校验是另一回事**：`python tools/check.py` 必须全绿才允许出包。
运行期不做闸门，构建期必须做闸门 —— 这两件事不要混。

## 9. 批量改字符串时，「边改边用旧下标」会删掉整段代码

**现象**：迁移脚本把 harness 从 267 KB 变成 174 KB，行数少 525 行，`busy` 只剩 1 处。
**原因**：先替换第一个内嵌字面量，第二个字面量的下标仍按原串计算，切口落在真实代码上。
**规则**：一次替换多处时，**所有下标都从原始串计算，最后一次性拼接**；
改完必须核对行数，并跑 `node --check`。

## 10. ELF 偏移是虚拟地址，不是文件偏移

**现象**：按 `abi` 里的偏移直接读 libgame.so，读到的首字全不对（例：伤害入口读到 `0x1e300a11`）。
**原因**：偏移是 vaddr，必须经 PT_LOAD 段换算成文件偏移；数据符号还可能落在 .bss
（`memsz` 内、`filesz` 外），根本没有文件字节。
**规则**：任何「按偏移读字节」的校验，先做 vaddr→offset，并对 `.bss` 单独处理。

## 11. 迁移后必须删掉旧目录

**现象**：新结构建好了，`src/d80/` 还在，于是同一个源有两份副本。
**后果**：搜索、改代码、判断「哪份生效」全部出错，弱模型会直接改到已废弃的那份。
**规则**：迁移脚本里必须包含「删除/归档旧位置」，并在校验里确认旧路径不存在。

## 12. 改代码用「整段」替换，不要用一行做锚点

**现象**：用「-- d79b：…」这样一行做 oldText 去替换一整块，结果只换掉了这一行，
剩下的旧代码原样留着；再叠加第二次替换，块结构就坏了（本次在规则配方那里发生）。
**原因**：ops_edit_file 是精确子串替换，不是「整段替换」；一行天然只能命中一行。
**规则**：替换一个逻辑块时，oldText 必须是从文件里读出来的完整块（按行号切片拼接），
替换后再读回确认结构；oldText 不唯一时补上下文，不要靠猜缩进。

## 13. 原生闸门不要写死间隔，否则覆盖上层调度

**现象**：引导要 25~36 秒才起来，日志里每次先 boot-retry-lost 再全量重推。
**原因**：CModule 闸门每次泵完写 c[0]=now+5000，把 JS 侧 labSetNext 按状态算好的
300/600/1500/400 ms 全部覆盖，等于把自适应退避废掉。
**规则**：原生侧只做「是否到点」判断与防重入下限（100 ms），下一次的时间由 JS 决定；
改这里必须同时看 labTickDelay 与 labSetNext。

## 14. 覆盖安装前必须先关游戏

**现象**：游戏开着的时候 `--install`，下次启动卡在引擎加载页（进度条不动，左下角 state 号不推进）。
**原因**：运行中的进程还握着旧 split 的 mmap，安装把它们换掉；再启动时引擎的加载状态机卡死。
**规则**：`adb shell am force-stop <pkg>` → 安装 → 冷启动。卡住时先强停再开，不要反复点跳过。

## 15. `liblab.original.so` / `liblab.clean.so` 不是残留，删了进不了游戏

**现象**：把 arm split 里这两个看着像构建残留的 so 删掉（能省 190 MB），装完游戏起不来：
`state.json` 停在 `booted:false`、`r:"attempt to call a nil value"`，之后连 tick 都不再更新。

**原因**：harness 自己要用它们 —— 基线 harness 里

```js
globalThis.labOriginalImage     = own.replace(/liblab.so$/, 'liblab.original.so');
globalThis.labOriginalNativeELF = own.replace(/liblab.so$/, 'liblab.clean.so');
```

（`own` 来自 `/proc/self/maps` 里 liblab.so 的实际路径）。前者是原始镜像，后者是干净的
libgame 副本，破完整性校验、打补丁都靠它们。`repack_harness.py` 的 `DROP_ENTRIES` 因此是空的。

**规则**：打包瘦身只能删「代码里没引用」的文件。删之前先在 harness 里 grep 文件名。

## 16. 取证代码不要塞进引导体

**现象**：为倒 UI API 名字表和迷彩调用计数，往引导体里加了两段 `do local unused=(function() … end)()`，
引导直接报 `attempt to call a nil value`，一秒一次重试、永远进不了大厅（d110/d111）。

**原因**：引导体会在 UI 库就绪前后反复执行，取证代码里任何一次调用出错都会把整段引导打断，
而这些 API 在早期 VM 里本来就可能只加载了一半。

**规则**：取证走 `cmd.json` 调试通道（进程运行 ≥120 s 后改 `debug.wzm.cmd` 属性触发，结果写 `out.json`），
或者只在 `pcall` 里跑；不要为了排查把可能抛错的代码放进引导路径。
## 17. 不要写私人大厅规则配方（BR 起图必崩）

**现象**：选重生岛点开始，起图约 20 秒后闪退；佛丹斯克直接退回大厅。tombstone 在
`libgame+0x25f67a0`，x0=0xffffffff，栈里能读到 "DEV ERROR 10609"。

**原因**：d79b 加的 `PRIVATE_MATCH.SetupMatchRulesRecipe('mgl_private_br_mini_*', …)`
与 `privateRecipe/gameType` 数据源写入。引擎按这份配方起图时抛 DEV ERROR，
错误上报路径随后空指针崩溃。5.0-Beta2 及更早的包**完全不写配方**，起图正常。

**规则**：BR 起图只写 dvar 与 `commonOption` 规则，不要碰配方名。`src/js/` 里出现
`.SetupMatchRulesRecipe(` 或 `privateRecipe:SetValue` 一律视为回归（搜索一遍再提交）。

## 18. 热更文件留着，测的就不是发布路径

**现象**：一直用 `dev.py run` 改 Lua 都正常，出包后行为却不对，或者模板改动像没生效。
**原因**：`dev_body.lua` / `dev_page.lua` 留在 media 目录里，harness 每次启动都读文件，
**永远不会走内联的 `defaultLua` / `LAB_PAGE_LUA` 路径**，构建结果根本没被执行过。
**规则**：出包回归前先 `python tools/dev.py clean`，重启后 `state.json` 的 `dev` 必须是
`false`，再谈这一版能不能发。

## 19. Windows 上 adb 守护进程起不来

**现象**：安装卡十几分钟没有传输；手动 `adb start-server` 报
`cannot open C:\Users\ADMINI~1\AppData\Local\Temp\adb.log: Permission denied`。
**原因**：adb 在 Windows 上优先用 `TMP`。只把 `TEMP` 指到 `work/tmp` 而 `TMP` 仍指向
系统临时目录（8.3 短路径 + 权限），守护进程起不来，客户端于是一直等。
**规则**：所有 adb 调用都走 `tools/lab.py` 的 `ENV`（`TEMP` / `TMP` / `TMPDIR` 都指向
`work/tmp`）；不要在 bash 里直接调 `adb.exe` 做安装。

## 20. 崩溃现场里 `details.address` 不是代码地址

**现象**：92 条真机现场里一大半的 `module` 是 `boot.oat` / `boot-framework.oat`，
看上去像 ART 崩了，反汇编 `libgame+0x16bd54c` 却发现那是引擎的 `sigaction`/`tgkill` 注册代码。

**原因**：`Process.setExceptionHandler` 的 `details.address` 是**故障地址**（被读/写的那块内存），
代码地址是 `details.context.pc`；再加上 `Backtracer.FUZZY` 会从栈上捡旧返回地址。

**规则**：模块归属一律用 `details.context.pc`；栈用 `ACCURATE`，失败才退回 FUZZY；
abort 类现场必须记 `__android_log_assert` 的 tag/fmt，否则等于没有现场。

## 21. 引导体抛错不等于"VM 状态丢失"

**现象**：`boot-retry-lost` / `pump-lost` 在 8 份日志里出现 94 / 70 次，
每次都会重新拼 115 KB 源码、`loadstring`、把整段引导体再跑一遍。

**原因**：`labPumpAt` 把"pcall 失败"统一当成"全局没了"，于是清 `labBootFn` 触发重推。
可 UI 半加载时引导体自己就会抛 `attempt to call a nil value`，这条环就变成死循环。

**规则**：引导体包一层 `pcall`，异常以 `ERR:` 前缀返回；重推只发生在
"函数真的不在"的时候。判断就绪要单独用一段几百字节的探针，不要把 115 KB 塞进未就绪的 VM。

## 22. 信号处理器里只允许写内存

**现象**：给崩溃记录器加上 `Backtracer.ACCURATE` 和栈转储后，OnePlus9（Android 14）每次启动
2 秒必崩：`SIGSEGV / SEGV_ACCERR`，`#00 open+8`，`Cause: stack pointer is not in a rw map`；
换回 Beta4 的原版 harness 却正常。

**原因**：引擎启动约 2 s 会吃一次**栈探针** SIGSEGV（ART 本来会自己处理）。Frida 的
`Process.setExceptionHandler` 回调是**在出事线程自己的栈上**跑的，此时栈已经到底：
libunwind（ACCURATE）先吃掉一截，最后的 `new File(...)` 在 `open+8` 的 `stp` 上二次崩溃。

**规则**：
1. 处理器里只记录寄存器到内存（`globalThis.labCrashRec`），**不解栈、不写文件**；
2. 落盘交给 200 ms 的 `labLogFlush`（进程还活着的信号一定跑得到）；
3. 真致命崩溃以 tombstone / 引擎错误钩子的 `crash-ctx.json` 为准。

## 23. Vulkan timestamp query 的读取不能阻塞、不能读未提交范围

**现象**：对局中装的 GPU pass 计时探针在 game 正常跑的情况下，harness 的命令通道
（`tools/lab.py`）全部超时，必须重启进程才恢复。

**原因**：`vkGetQueryPoolResults` 读取时没带 `VK_QUERY_RESULT_WITH_AVAILABILITY_BIT`，
而且一次读了整个 query pool（包含还没写入的索引）；驱动把 JS 线程阻塞住，命令桥不再回应。
另外这个函数的第 5 个参数是 `size_t dataSize`（64 位），不是 `uint32_t`：写成
`['pointer','pointer','uint','uint','pointer','pointer','ulong','uint']` 会直接抛
`expected a pointer`（基线 `labGpuFrameEnd` 里的签名就是这个错误写法）。

**规则**：读取只用 `flags = 64BIT | WITH_AVAILABILITY`，按帧只读实际写过的
`[base, base+2*passCount)`；不可用时跳过，不要在热路径上等待查询完成。
探测脚本在用户对局中运行时尤其要短、可自动 detach。

## 24. LAN 命中音效：本地 clientNum 要动态读，guest 命中不在 `0x40a4a90`

**2026-12-18 21:14 runtime 更正**：`cg(0xe9b48d8)+0x107a70+0x2c0` 就是当前本地 `clientNum`，
不是错的字段：同一局/相邻局探针先后读到 3、1，单机读到 0。旧记录里的 0/4/7 是不同时刻的读数，
不能当成“不是本机编号”；把 `clientNum==0` 写死也不行（0 是 host 编号）。两处（damage 的
`ent+0x168→ps+0x2c0` 与 kill 的 `x1`）都改为每次事件读的那个值。

**但是只改 damage 入口不够**：LAN guest（lc=1）的 582 条 `0x40a4a90` 里 attacker==lc 为 0 条，
而临时按 same-CN 的 kill 分支能到 8 次；guest 的本地命中经 `0x250b2f0` 的 hit alias 进入。
所以 `snd_replace.js` 还在替换后的 `cm.snd_alias_voice` 里识别 4 个命中 alias，在它们被静音前
触发 `playHit`（12ms 去重，和 damage 入口共用）。

**规则**：保留 `localClientNum()` 的每次读取，不要缓存；不要回退成 `==0`；若再看到 guest 命中
无声，先看 `state.aliasHits`/alias id。
