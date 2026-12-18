# 架构

## 1. 进程与线程

游戏是单进程多线程。我们对下面这些线程有直接影响：

| 线程 | 我们在这里做什么 | 约束 |
|---|---|---|
| 引擎主线程 | `lua_pcall` 门控、菜单回调 | 不能长阻塞、不能写 FUSE |
| 渲染/呈现线程 | present 帧采样 | 每帧一次，零分配 |
| Frida JS 线程 | 文件读写、设置落盘、命令通道 | 不做引擎调用 |
| UI Lua VM | 引导体、`__labPump`、页面 | 只在 VM 上跑 |

## 2. 注入边界

```
官方 apks ──(只换 arm split 里的 liblab.startup.so / base split 的启动页)──> 发布包
                                                                              │
                          基线 harness（Beta8 原样，自带 CModule 闸门）        │
                            ├─ 受控追加 1：const defaultLua（引导体）
                            ├─ 受控追加 2：const LAB_PAGE_LUA（页面）
                            ├─ 受控追加 3：GFX 白名单键
                            └─ 受控追加 4：/* GENERATED:* */ 块（src/js）
                                                                              │
                        CModule 门控 lua_pcall ◄───────────────────────────────┘
                            原生侧：比指针 + 比时钟
                              NativeCallback
                                        │ 只有到点才回 JS
                                        ▼
                        UI Lua VM：loadstring(引导体) 一次
                                        │
                        __labBody310（已编译）/ __labPump（稳态）
```

关键点：

1. **稳态只调 VM 里已有的函数**，不再反复推源码；引导体只解析一次。
2. 除了上面四处，产物与基线 harness 逐字节一致 —— 新增逻辑只有两个入口：
   写进 `src/lua/`（VM 侧）或写进 `src/js/` 的 GENERATED 块（原生侧）。
   往 `archive/build-line/lab_startup.template.js` 里写代码**不会进包**。

## 3. 模块职责

| 位置 | 职责 |
|---|---|
| `src/lua/boot_*.lua`（8 段） | 对局状态机、人机分配、规则写入、配装策略、大厅自救、HUD 切换 |
| `src/lua/lab_page.lua` + `src/lua/part_*.lua` | 菜单与子页（设置 / PC 端 UI / 对局 / 局域网 / 战区），只收集选择，不直接改引擎状态 |
| `src/js/*.js` | 原生侧（拼进泵分派的 GENERATED 块）：退局 NOP、帧率上限、战区进场 dvar、战区导演、经典地图安装器（`oldmap_install.js` 分段）、Vulkan 绘制批处理（`gpu_batch.js`）、字符串池位图分配器（`pool_fast.js`） |
| `src/web/index.html` | 启动页（进 `base.apk`，与 harness 无关） |
| 基线 harness（`unpacked/harness/baseline.js`） | 泵、CModule 闸门、日志/崩溃落盘、设置与配装持久化、命令通道、渲染比例注入 —— **只读，通过四处受控改动扩展** |
| `src/native/` | CModule / NDK 的 C 代码与 ABI 记录；落地方式仍是 GENERATED 块（11 段已接入） |

**边界规则**：Lua 只描述「想做什么」，JS 只做「原生侧怎么做」。
Lua 不得直接写文件，JS 不得直接改菜单状态。

## 4. 数据流

```
用户改选项 ──> lab_page 写 lab.pendingSettings
        ──> __labPump 返回 'settings-save:{...}'
        ──> JS 解析并写 local-settings.json
        ──> 下次启动 JS 读回，注入到页面初始值
```

配装持久化按 otherwzm records 模型（`src/lua/boot_equip.lua`）：成功 `.set()` 把带类型 path 的记录入队，
每个新 UI VM 启动时按顺序完整重放并 `get()` 严格验值；没有脚本侧树形快照、reapply 或按时间预算的补写。

## 5. 对局状态机

`ProjectWZMMatchStart.phase`：

| phase | 进入条件 | 该阶段允许做的事 | 退出 |
|---|---|---|---|
| `idle` | 初始 / 失败回滚 | 接受点击 | 点开始 → `hosting` |
| `hosting` | 已捕获选择 | 写人数 dvar | 2 tick → `create` |
| `create` | 主菜单可见 | 建私人大厅 | → `start` |
| `start` | 大厅已建 | 写跳过开场 dvar | → `arming` |
| `arming` | party 已存在 | 写配方、写人机 | 3 tick → `startPending` |
| `startPending` | 一切就绪 | 调 StartPrivateMatch | 成功 → `loading`；失败 → `idle` |
| `loading` | 已请求起图 | 什么都不做 | 引擎接管 |

**不变量**

1. 配方只在 `arming` 写一次。写入口必须通过 `rawset(_G,'__labApplyBrRecipe',...)` 导出：
   该函数定义在 1206 行结束的 IIFE 内，而状态机在 1214 行之后定义，局部变量在那里不可见。
   曾经直接 `pcall(applyBrRecipe,...)`，拿到 nil 后 pcall 只返回 false，错误被静默吞掉，
   阶段照常推进 —— 表现为「BR 能开局，但配方从没写进去」。
2. 难度在 `startPending` 固定到 `ProjectWZMMatchDifficulty`，后续只读这一处。
3. `StartPrivateMatch` 失败必须立刻回 `idle`，不能靠超时兜底。

## 6. 调度

- `__labPump` 由桥驱动（约 0.4 s 一次），是唯一必须存在的驱动源。
- 引擎 UI 定时器（`root:Wait(600)`）负责菜单可见性相关逻辑。
- 两者都会调用同一套函数，所以状态推进必须幂等：同一个 tick 被重复执行就会坏的状态转换，属于 bug。

## 7. 失败处理

- 泵：先复位 `busy` 再 `setTop`，且 `setTop` 单独 try。
- 日志：只写内部存储；媒体目录只做命令通道。
- 崩溃：写 `crash/last.json` 并导出日志，不在崩溃路径里做重活。
