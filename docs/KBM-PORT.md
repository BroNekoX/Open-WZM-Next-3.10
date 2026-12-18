# KBM-PORT · 对局内键盘 + 鼠标（otherwzm build 202612132246）移植评估

结论先说：**2026-12-14 按上游 202612132246 重新启用。** 上一版（202612131240）在无手柄手机上
不驱动角色：对局中键鼠事件能到钩子（`used:true`、`km.on:1`、`armed hooks:7`），但引擎的控制器
poll `0x25f41c0 -> 0x2afc904` 一帧都没执行（详见 §9 的取证）。上游 1930/2030/2130 三版补的正是
这个根因：poll 与 `IsControllerConnected` 只在「有手柄」时成立，游戏因此一直走触摸输入。
新版 C 侧在 poll 的 `0x25f4244` 与 `IsControllerConnected` 的 `0x25f321c` 两个精确返回点把
controller 0 回答成「已连接」，并在输入类型 `0x139eb70` 上把 controller 0 回答成 2（手柄）；
合并、鼠标 1:1 视角、鼠标绝对坐标回退、键位提示文字按上游原文移植。默认仍由设置页
「启用键鼠」控制（关 = 不 attach）。设备复验清单见 §10；2026-12-15 追加的指针捕获见 §11。

- 源码：`src/js/kbm.js`（块内自带 CModule 的 C 源码原文）
- 接线：`tools/clean_base.py` 的 `JS_KBM` + `splice_js()`（锚点 `JS_ANCHOR_SETTINGS`）+ `allowed` 集合里的 `labkbm`
- 偏移：`abi/3.10-cn.json` 里 8 条新符号（`ga_onTouchEventNative` … `key_prompt_text`），首字 sig 由
  `tests/abi/verify_offsets.py` 对着本机 `ref/libs/libgame.so` 核
- 测试：`tests/js/kbm_test.js`（83 条行为断言）、`tests/python/test_kbm.py`（16 条，含 C 源码逐字节比对）

上游素材（只读）：

| 素材 | 用途 |
|---|---|
| `ref/thirdparty/otherwzm/wzm_bundle_202612131240.json` → `js` 里的 "keyboard + mouse in a match [kbm]" 段 | JS 主体（`work/tmp/kbm_section.js` 是 lead 抽出来的副本） |
| 同文件 → `kbm` 字段（7997 字节） | CModule 的 `kbm.c` 原文 |
| `ref/thirdparty/otherwzm/WZM-RC52/recomp_lab/wzmGraphics.lua` | 旧版菜单/设置写法（本轮没用到；键位编辑 UI 若要做，参考它的 `key = '...'` 行式布局） |

---

## 1. 依赖盘点（逐项）

「本项目」列：✅ 现成可复用；🔧 本轮自己补；❌ 没有且本轮不补（缺口见 §5）。

### 1.1 运行时 / 框架

| 上游符号 | 上游是什么 | 本项目 | 处理 |
|---|---|---|---|
| `b` | libgame.so 基址（上游 harness 注入 `X.b`） | ✅ `Process.findModuleByName('libgame.so').base`，`src/js/settings_runtime.js` 同款 | 块内自取 |
| `Memory` / `Interceptor` / `CModule` / `NativeFunction` | Frida 全局 | ✅ labfix / labgfx / oldmap / brd 都在用 | 直接用 |
| `ptr()` | Frida 全局 | ✅ | 直接用（懒取，装载时不调） |
| `nfp(p, r, a)` | `new NativeFunction(..., {exceptions:'propagate'})`：不让 Frida 把 ART 的「故意的」缺页/悬挂检查当异常 steal 掉（上游 2026-12-04 的 19 次触摸崩溃就是这个） | ❌ 没有同名 helper | 🔧 `JI()` 里每个 JNI 函数都带 `{exceptions:'propagate'}` |
| `log(tag, obj)` | harness 日志 | ✅ 本项目每个 JS 块都用 | 直接用 |
| `S` / `snum(k, d)` | 上游 `wzm_settings.json` 的设置对象与读取 | ❌ 本项目设置真源是 `local-settings.json` 的 `settings`（`labSaveSettings`），没有 `S`/`snum` | 🔧 块内 `S.cfg` + `num()`；外部用 `labKbm.applySettings(settings)` 注入 |
| `saveSettings()` | 上游落盘 | ❌ | ❌ 不做（键位持久化应该走页面/Lua 的设置提交，见 §5） |
| `luaStr()` / `kbCfg()` | 把键位拼成 Lua 配置行喂给菜单 | ❌ | ❌ 不做（没有 Lua 键位页） |
| `on('kbm')` / `on('pad')` / `on('padhooks')` | 上游 `wzm_safe.json` 的功能开关 | ❌ | 🔧 换成本项目的显式开关：`globalThis.labKbmOn===true` + 设置键 `keyboard_mouse` |

### 1.2 JNI 辅助

| 上游符号 | 上游实现 | 本项目 | 处理 |
|---|---|---|---|
| `J(env)` | 把 `JNIEnv*` 的函数表按固定下标（FindClass=6、GetMethodID=33、CallIntMethodA=51、CallFloatMethodA=57、ExceptionCheck=228…）包成对象并按表指针缓存 | ❌ 没有 | 🔧 块内 `JI(env)`，同一套下标（jni.h 的公开 ABI，不是游戏偏移），缓存按函数表指针 |
| `cs(s)` | `Memory.allocUtf8String` 的常量串缓存 | ❌ | 🔧 块内 `cs()` |
| `mid(env, obj, cache, name, sig)` | `GetObjectClass` + `GetMethodID`，按类缓存 | ❌ | 🔧 块内 `mid()`；KeyEvent 与 MotionEvent 各一份缓存（上游 `kbKM`/`kbMM` 的同一做法） |
| `envHere()` | 从 `libart.so` 的 `JNI_GetCreatedJavaVMs` 拿当前线程 JNIEnv（必要时 AttachCurrentThread） | ❌ | 🔧 `envNow()`：只用于 `stop()` 与指针捕获超时释放；正常输入仍用被 hook 的 JNI 原生入口入参 |
| `intMask` / `uid` / `uptimeMs`（合成事件用） | 合成 MotionEvent 的时间戳 | ❌ | ❌ 不做（没有合成事件） |

### 1.3 原生 hook 点（全部 static，见 §2）

| 上游地址 | 作用 | 上游怎么挂 | 本项目 | 证据 |
|---|---|---|---|---|
| `0x2afc904` | 控制器 poll 0x25f41c0 里的状态搬运；键鼠在 `onLeave` 合并进 `img+0xd7ec740` | CModule `kbm_pad_leave` | 🔧 挂 `onLeave`（C） | static |
| `0x4893c38` | `int f(int device)` 手柄连接状态 | CModule `kbm_stat_enter/leave` | 🔧（C） | static |
| `0x20e2924` | 手柄转视角（client 索引入参） | CModule `kbm_look_enter/leave` | 🔧（C） | static |
| `0x1f6e05c` | 「按键 -> 提示文字」 | CModule `kbm_key_enter/leave` | 🔧 挂上但 `km.prompt` 恒 0 = 不生效 | static（地址/ABI）+ hypothesis（语义） |
| `0x48a82e0` / `0x48a8338` | GameActivity `onKeyDownNative` / `onKeyUpNative` | JS `Interceptor.replace` + `NativeCallback` | 🔧 JS `Interceptor.attach`（见 §3.3 的差别） | static |
| `0x48a827c` | GameActivity `onTouchEventNative`（鼠标事件走这里） | 同上 | 🔧 同上 | static |
| `0x48a80e0` | `onSurfaceChangedNative`（窗口宽高） | JS hook 存 w/h | ❌ 本块不读（菜单鼠标才需要） | static |
| `0x25f41c0` | 控制器 poll 本体 | 不 hook（只在 0x2afc904 与 0x25f4244 的调用点做判断） | 同上 | static |
| `0x1cb9630` + `0x5f81018` | 提示文字重解析（directive invalidation + phase flag） | C 在 `kbm_pad_leave` 里直接调 | ⚠️ **未验证**：只有 `km.prompt` 变化时才会调，本块恒 0 → 默认路径永不执行 | 上游注释（hypothesis） |
| `0xba11cb8` / `0xba11ca4` / `0x565ee38` | 上游的「是否在对局」判定 | JS `kbInMatch` | ❌ 换成 `globalThis.labInMatch`（`src/js/fps_cap.js` 在 `local-play:started` 置 1、`boot-ok` 置 0，本项目 runtime） | 本项目 runtime |

### 1.4 数据/配置契约

| 上游 | 本项目 |
|---|---|
| `wzm_settings.json` 的 `keybinds`（`{action: "W,Up"}`） | 🔧 `labKbm.applySettings({keybinds:{...}})`，键名与上游一致（`move_forward`、`fire`…）；解析规则也一致（逗号分隔、别名归一、`none` 丢、最多 4 个） |
| `mouse_sensitivity` / `mouse_sensitivity_y` / `mouse_ads_scale` / `invert_y` / `aim_toggle` / `kbm_prompts` / `keyboard_mouse` | 🔧 同名的数字键，走同一个 `applySettings` |
| `bundle.kbm`（C 源码字段） | 🔧 原文内嵌在 `src/js/kbm.js` 的 `KBM_C` |
| `KMO`（struct KM 的偏移表） | 🔧 同表照搬，`tests/python/test_kbm.py` 用 struct 与 C 对账 |
| 上游 `kbTexts()` 往 `km.txt[1..19]` 写提示串 | ❌ 不写（prompt 关） |

### 1.5 上游有、本项目明确不搬的部分

`padSet`/`padDev`/`padLast`（手柄/触屏切换状态机）、`nav`/`keyNav`/`stickNav`（手柄导航）、
`kbMenuMouse` + `touch()` + `winSize()`（菜单里鼠标当手指）、
`kbFake()`（`wzm_kbm.txt` 假输入调试通道，要写 `/sdcard`）、`kbSetBinding`/`kbCapture`/`kbCmd`（键位捕获 UI）、
`kbCfg()`（喂 Lua 菜单）。

---

## 2. 证据（对本机 `ref/libs/libgame.so`，sha256 `1f2ec35c…`，91,196,224 字节）

### 2.1 GameActivity 的四个 JNI 原生入口（static）

`.rodata` 0xeb7e8 起是一张 JNINativeMethod 表（记录 24 字节：名字串指针 / 签名串指针 / 函数指针，
名字与函数之间隔着两个槽，实测按 0x18 步进即可对上）。逐条解开：

```
0xeb830  onSurfaceChangedNative    fn 0x48a80e0   (JLandroid/view/Surface;III)V
0xeb908  onTouchEventNative        fn 0x48a827c   (JLandroid/view/MotionEvent;)Z
0xeb950  onKeyDownNative           fn 0x48a82e0   (JLandroid/view/KeyEvent;)Z
0xeb998  onKeyUpNative             fn 0x48a8338   (JLandroid/view/KeyEvent;)Z
```

四个入口的反汇编形状一致：`stp x29,x30,[sp,#-0x20]!` → `cbz x2`（handle 判空）→ 从 `[x2+0xb8/0xc0/0xc8]`
取成员函数指针 → `mov x1,x3` 后跳过去。即 `(JNIEnv*, jobject, jlong handle, jobject event)` 的 JNI thunk，
与 JNI 规范一致；`onSurfaceChangedNative` 多三个 int（format/w/h）。

**这就是「输入来自真实 Android 输入事件」的证据**：本块的键鼠事件只从这三个入口进来，没有任何
`InputDevice` 轮询或猜出来的偏移。

### 2.2 鼠标 1:1 视角 `0x20e2924`（static，逐条对上 C 的写法）

```
0x20e2960  adrp x8,#0x5657000 ; ldr x8,[x8,#0xa00]   ; [0x5657a00] = clients 数组
0x20e2968  ldr  x19,[x8,w0,sxtw#3]                   ; cl = clients[client]
0x20e2a00  mov  w8,#0x32ec ; movk w8,#1,lsl#16       ; 0x132ec
0x20e2a08  add  x24,x19,x8                           ; 键地址 = cl+0x132ec
0x20e2a10  add  x23,x19,#0x42c / 0x20e2a18 +0x430 / 0x20e2a3c +0x434
0x20e2a1c  eor  w11,w8key,w23   ; t = key ^ (u32)(cl+0x42c)
0x20e2a2c  mul  w11,w13,w11     ; m = t*(t+2)
0x20e2a34  eor  w9,w11,w9       ; v.u = *(u32*)fa ^ m
0x20e2b50  add  w8,w9,w8        ; 键 += [cl+0x50]（冻结标记参与递增）
0x20e2bdc  str  w9,[x19,#0x42c] ; 加密后写回
```

`kbm.c` 的 `kbm_look_leave` 用的就是同一套：`cl+0x132ec` 当键、`cl+0x42c/+0x430` 当角度、`t=key^fa`、
`m=t*(t+2)`、`v = *(u32*)fa ^ m`，以及「键没变且 `[cl+0x50] != 0` 就跳过（视角被冻结）」。**这是 static，
不是猜的。**

### 2.3 控制器状态搬运 `0x2afc904`（static，字段逐个对上）

它是 poll `0x25f41c0` 的第一条 `bl` 的目标（0x25f41dc），函数体只有 35 条指令，以 `x8 = 0xd7ec748` 为基址：

```
ldr  w10,[x8]              ; c+0x08  Paddleboat 原始按钮（源）
ldr  w9, [x8,#0x34]        ; c+0x3c  当前按钮
stp  w10,w9,[x8,#0x34]     ; c+0x3c := 原始，c+0x40 := 上一帧当前（边沿靠这个）
ldur d0, [x8,#0x3c]        ; c+0x44  当前扳机（lt, rt）
stur d0, [x8,#0x44]        ; c+0x4c  上一帧扳机
                      …  (0x5695f5c 的两个常量做 (x-off)/(1-off) 并 fmax 0)
ldur q1, [x8,#0x4c]        ; c+0x54  当前左摇杆（lx, ly, rx, ry）
stur q1, [x8,#0x5c]        ; c+0x64  上一帧摇杆
```

`kbm.c` 用的基址是 `0xd7ec740`（比 asm 的 `0xd7ec748` 小 8），于是：按钮 `c+0x3c`=asm+0x34 ✅、
扳机 `c+0x44`=asm+0x3c ✅、左摇杆 `c+0x54`=asm+0x4c ✅。三处写入点全部落在引擎自己刚写的那几个字段上，
**不存在差一帧的问题**（当前值在 +0x3c/+0x44/+0x54，上一帧在 +0x40/+0x4c/+0x64）。

### 2.4 手柄连接状态 `0x4893c38`（static）

`int f(int device)`：`cmp w0,#7; b.hi` 越界返回 0 → 锁 → `[[0x5674890]] + device*0x5a0 + 0x4cb8`。
`kbm.c` 的 `kbm_stat_leave` 只在「调用者是 poll（返回地址 0x25f4244）且 arg0==0 且返回 0」时改成 1，
与本函数形状一致。

返回值判据也对上了：poll 在 `0x25f4240` 调的其实是 veneer `0x4891c68`，而它**第一条就是 `b #0x4893c38`**
（尾跳，不改 x30）—— 所以进到 `0x4893c38` 时返回地址仍然是 `0x25f4244`。这也是上游挂 `0x4893c38`
而不是挂 veneer 的原因：挂在 veneer 上，尾跳会让钩子只看到 veneer、看不到 poll 的返回地址。

### 2.5 提示文字 `0x1f6e05c`（地址 static / 语义 hypothesis）

`const char* f(int ctx, int keynum)`：`cmp w1,#0xd9` 上界、`0xba15980 + keynum*8` 表、返回 `char*`。
能证明的是「按 keynum 取一个字符串指针」。上游注释说它是按键提示、`txt[1..19]` 对应手柄按钮编号 ——
**这条只有上游说法，本项目没有 runtime 证据**，所以本块 `km.prompt` 恒 0（`kbm_key_leave` 直接 return），
`kbTexts()` 也不写 `km.txt`。

### 2.6 本轮验证方式（可复现）

```bat
python tests/abi/verify_offsets.py      :: 8 条新偏移的首字 sig 对 ref/libs/libgame.so
python tests/python/test_kbm.py         :: 源码契约 + C 原文比对 + 接线 + 行为
node tests/js/kbm_test.js               :: 71 条行为断言（假 Frida）
```

---

## 3. 落地形态

### 3.1 开关（默认关）

```js
// 什么都不做：只定义了 globalThis.labKbm
// 打开（显式）：
globalThis.labKbmOn = true;
globalThis.labKbm.boot({settings:{keyboard_mouse:1, mouse_sensitivity:1.0, keybinds:{fire:'F'}}});
// 关：
globalThis.labKbm.stop();
```

`boot()` 的判定顺序：`enable`（或 `labKbmOn===true`）→ 设置键 `keyboard_mouse` → `install()`。
缺任一环都返回 `{ok:false, why:'off'|'disabled-in-settings'}`，**一次 Frida 调用都不发**（测试有断言）。

### 3.2 装载语义

- 整个块是 `if(!globalThis.labKbmArmed){...}` 里的一个 IIFE；泵每拍只是判一个布尔。
- 装载时不 `findModuleByName`、不 `Interceptor.attach`、不起定时器、不 `Memory.alloc`、不编译 CModule。
- 唯一入口 `boot()`；`install()` 里才有副作用。

### 3.3 与上游的两处主动差异（都是为了让失败可见）

1. **输入 hook 用 `Interceptor.attach` + `onLeave` 改返回值，不用 `Interceptor.replace`。**
   上游 `nfp(A_KEYDOWN, …)` 在 `Interceptor.replace` **之前**建 NativeFunction，再在 replacement 里调它；
   在 Frida 里这条路径依赖「原始入口被 replace 之后 NativeFunction 仍打到原函数」的隐含行为，语义不明确，
   `attach`+`retval.replace(1)` 效果等价（JNI 返回 true = 事件已被处理）且不会自递归。
2. **CModule 编译失败/缺符号 = 明确失败，不降级。** `no-cmodule` / `cmodule-failed: …` /
   `cmodule-missing: <符号>` 三种原因原样返回并 `log`；已经挂上的 hook 会被逐个 detach，不留半挂状态。
   本机没有 arm64 工具链，**C 源码能否在 CModule 里编译通过只有设备能证明**（见 §5）。

### 3.4 语义（与上游一致的部分）

- 键位表：21 项（20 个动作 + `free_mouse`），默认键与 PC 版一致；别名 `Esc`/`LShift`/`Ctrl`…；最多 4 个键。
- 映射：`move_*` → 左摇杆（Android 方向，右/下为正，斜向 ×0.7071）；`fire/aim` → RT/LT；其余 → XInput 位。
- 鼠标：`kdeg = 0.022*4.5*sens`（1.0 = 0.1 度/count），瞄准 ×`mouse_ads_scale`（默认 0.6），垂直再 ×`mouse_sensitivity_y`，
  `invert_y` 反号；右移 = yaw 变小、下移 = pitch 变大（与 `+0x42c/+0x430` 的方向一致，取自上游 C 的 `add[]`）。
- 最短按下 60 ms（30 fps 两帧），滚轮「按下」窗口 120 ms。
- 对局判定用 `globalThis.labInMatch`；`free_mouse`（Alt）按住 = 不接管，菜单打开 = 不接管。

---

## 4. 改了哪些文件

| 文件 | 改动 |
|---|---|
| `src/js/kbm.js` | 新增。GENERATED:labkbm 块（含 kbm.c 原文），约 27 KB；2026-12-13 追加 14 个候选键的 keycode<->键名表与 `kbm_<action>` 数值键位 |
| `src/js/settings_runtime.js` | `applyGfx()` 末尾 `kbmSync(gfx)`：settings-save 的 gfx 交给 labKbm；`keyboard_mouse=1` 且未启动才 boot，0 时 stop；失败只 log 一次 |
| `src/lua/part_settings.lua` | `STG_TABS` 加「键鼠 / 键位」（8 个页签）；键鼠页 4 项 + 键位页 21 行（两列 × 11、行高 56px），点按循环候选键 |
| `tools/clean_base.py` | 新增 `JS_KBM` 读取；`splice_js()` 里拼 `labkbm`（锚点 `JS_ANCHOR_SETTINGS`）；`check_assembled` 的 `allowed` 加 `labkbm` |
| `abi/3.10-cn.json` | 新增 8 条符号（4 个 GameActivity 原生入口 + 4 个游戏内挂点），每条带首字 `sig` 与 note |
| `tests/js/kbm_test.js` | 假 Frida 下的 83 条行为断言（新增键码 <-> 键名、`kbm_<action>` 数值键位） |
| `tests/js/settings_runtime_test.js` | 53 条；新增 settings-save -> labKbm 的 applySettings/boot/stop/失败只 log 一次 |
| `tests/python/test_kbm.py` | 16 条（源码契约 / C 原文逐字节 / 接线 / 行为 / 指针捕获 dex 校验） |
| `tests/python/test_settings_kbm.py` | 新增 7 条：页签顺序/数量/几何、键鼠页 4 项、键位页 21 行、点按循环、gfx 数值、与 kbm.js 的 ACT/KEY 对账 |
| `docs/KBM-PORT.md` | 本文 |
| `CHANGELOG.md` | 一条「为什么」 |

没动：`ref/`、`reverse/`、`unpacked/`、`archive/`、`work/tmp` 的既有产物、Lua、启动页。

---

## 5. 缺口（本轮不做，或必须设备验证）

### 5.1 只能设备验证的（按风险从高到低）

1. **CModule 能不能编译**：`kbm.c` 用了 `<gum/guminterceptor.h>` / `<glib.h>` / `gum_invocation_context_*`，
   这依赖 Frida 的 CModule 内置头与符号。本机没有 arm64 工具链，离线无法证伪。
   失败时 `install()` 返回 `cmodule-failed: <原因>` 或 `cmodule-missing: <符号>`，不会挂半截。
2. **合并是否真的驱动角色**：字段映射 static 已对上（§2.3），但「写 `c+0x3c/+0x44/+0x54` 之后引擎接下来读的就是它」
   只有 runtime 能证。验证办法：只开 `move_forward`，看角色是否前进；不动就检查是否需要同时写 `c+0x08`（原始源）。
3. **0x2afc904 的挂钩时机**：`onLeave` 在引擎搬完之后，理论上就是最终值；若出现「一帧延迟」，改成 poll 的
   `0x25f41e0`（bl 之后那条）onEnter 再测。
4. **鼠标事件到底走哪个入口**：`onTouchEventNative` 里判 `SOURCE_MOUSE(0x2002)` / `SOURCE_MOUSE_RELATIVE(0x20004)`、
   相对轴 27/28（`AXIS_RELATIVE_X/Y`）。某些机型/注入方式只有绝对坐标 → 本块照旧不接管（`rx/ry` 全 0 时不累加），
   表现为「鼠标能点但不转视角」，不是崩溃。
5. **视角 ±85° 钳制**：`kbm.c` 读 `0xb82081c`（渲染 pitch）做钳制；该地址本轮没有单独 static 证据，
   只在 `kbFake` 的调试读数里出现过（上游）。值不合理时 C 会 `continue`（不加），不会写坏。
6. **提示文字**：`0x1f6e05c` 的 keynum 语义、`0x1cb9630`/`0x5f81018` 的调用副作用都未验证 → **保持 `km.prompt=0`**。
   想开的时候先只改 `push()` 里 `KMO.prompt` 那一行，并接受「可能每次按键都调一次引擎重解析」的代价。

### 5.2 本轮明确没搬的功能（要就另开任务）

- 菜单里鼠标当手指（合成 MotionEvent + `onSurfaceChangedNative` 取窗口宽高 + 70 ms 最短触摸）
- ~~鼠标指针隐藏（PointerIcon TYPE_NULL / TYPE_ARROW，要 `envHere()` + `target.thiz`）~~
  已于 2026-12-15 与指针捕获一起落地（§11）；不再是缺口。
- 按键捕获 UI（`kbCapture`/`kbSetBinding`，要跨 VM 通道）：本轮只做设置页的「点按循环候选键」，不是捕获。
  键位持久化已落地（数值键码写 gfx / local-settings.json，重启由 labgfx 冷启动回灌）；`kbCfg()` 喂 Lua 菜单不做。
- `wzm_kbm.txt` 假输入调试通道（要写盘，违反本项目的热路径写盘禁忌）
- 手柄导航 `pad_nav`（与本任务无关，是上游另一套）

### 5.3 后续接法建议

1. ~~Lua 设置页加一页 `KEYBOARD + MOUSE`~~ 已落地：`src/lua/part_settings.lua` 的「键鼠 / 键位」两页（见 §8）。
2. ~~`settings-save` 里加 `labKbm.applySettings`~~ 已落地，但接在 `labgfx.applyGfx()`：`settings-save` 的 gfx
   子树由 `clean_base` 的 `labfpsget` 解析后唯一送进 labgfx/labfps，键鼠设置全在这棵子树里。
3. 设备验证顺序：在设置页打开「启用键鼠」→ 看 `log('wzm-kbm')` 的 `armed` / `ready` 行 →
   只测 `move_forward` → 再测扳机 → 最后测视角。任何一步不对就把开关关掉（`stop()`，不残留 hook）。

---

## 6. 设备验证步骤（留给主代理，本轮没碰设备）

```lua
-- 1) 装包含 labkbm 的包（python tools/pack.py --splits-only + 安装），进大厅，抓 log：
--    应看到 wzm-kbm 的 {msg:'keyboard+mouse armed', img, hooks:7}（或带原因的错误行）
-- 2) 显式打开（任何能执行 JS 的地方，或临时在 Lua 侧经 labjs 通道）：
globalThis.labKbmOn=true; globalThis.labKbm.boot({settings:{keyboard_mouse:1}});
-- 3) 进对局，按 W：角色应前进；按 Space：跳；左键：开火；右键：瞄准；移鼠标：视角 1:1 转动
-- 4) 按 Esc：应打开暂停菜单（此时 active=false，键回到游戏）
-- 5) 关掉：globalThis.labKbm.stop()；确认 log 有 'keyboard+mouse off'，键鼠不再驱动角色
```

失败判读：`no-cmodule` = harness 里没有 CModule（不该发生）；`cmodule-failed: …` = C 编译不过（把原因原样上报）；
`cmodule-missing: …` = 编出来的模块缺符号（Frida 版本差异）；`attach-failed: …` = 地址被别的 hook 占了或模块没加载。

---

## 7. 风险

1. **性能**：`0x2afc904` 每帧一次 C，`0x20e2924` 每帧一次 C；JS 侧只有输入事件与 100 ms 一拍。C 侧是
   `km.on` 为假时几乎立即返回，默认（不开）时 hook 根本不存在。
2. **线程**：JS 只在输入回调（输入线程）与定时器线程写 `km` 的 int/float/double；C 在引擎线程读。
   `msx/msy` 是 64 位 double，理论上可能撕裂；上游同写法在设备上跑过，本轮没改。
3. **`Interceptor.attach` 在 JNI 原生入口上**：这几个入口是热路径（每次触摸/按键）。只在显式开启时才挂；
   菜单/大厅也挂着（因为要判断 in-match），回归时注意大厅触摸是否有额外延迟。
4. **误判 `labInMatch`**：它由 Lua 泵的消息驱动；泵停摆时 `labInMatch` 可能停在 1 → 键鼠在对局外仍接管。
   这一条与本项目其它块同一个依赖，不是本块新增的风险。
5. **C 源码是原文**：`tests/python/test_kbm.py` 会拿 `ref/…json` 的 `kbm` 字段逐字节比对；改 C 必须有意为之。

---

## 8. 设置页接线（键鼠 / 键位，2026-12-13 追加）

### 8.1 页签与几何

- `STG_TABS` 从 6 个加到 8 个：显示 / 图像 / 细节 / 高级 / **键鼠** / **键位** / 改名 / 关于。
- 页签仍是竖排 `y = -460 + (i-1)*100`、高 86：第 8 个 `y = 240..326`，
  「完成」在 `y = 392..476`，间隔 66px，**不重叠**；相邻页签之间也没有重叠。
- 键位页：21 行，两列 × 每列 11 行，`x = -730 / 140`、列宽 850、行距 68、行高 56（>=44px 可点），
  最后一行下沿 344，页面说明行 356..384，仍在「完成」之上。

### 8.2 键位映射表（页面候选键 = `kbm.js` 的 `KEY`，测试逐项对账）

| 键名 | 键码 | 来源 |
|---|---|---|
| Mouse1 / Mouse2 | 900 / 901 | 本项目私有码（gfx 白名单 [-1,1000]，不与 Android keycode 冲突） |
| W / A / S / D | 51 / 29 / 47 / 32 | Android `KEYCODE_W/A/S/D` |
| Space | 62 | `KEYCODE_SPACE` |
| Ctrl / Shift | 113 / 59 | `KEYCODE_CTRL_LEFT` / `KEYCODE_SHIFT_LEFT` |
| F / G / V | 34 / 35 / 50 | `KEYCODE_F/G/V` |
| Tab | 61 | `KEYCODE_TAB` |
| None | -1 | 不绑定（`parseBinds` 会丢掉 `none`） |

点按一行 = 在 14 个候选键之间循环，只改当前动作；写 `gfx['kbm_'..action] = 键码` 后
`labKbm.applySettings` 用 `KEY` 表反查键名，`bindText` 才认。没改过的动作仍用 kbm.js 的多键默认值
（页面显示 `W,Up（默认）` 这种原文，不落盘）。

### 8.3 数据流

```
part_settings: gfx[key]=数值 + lab.pendingSettings=true
  -> pump: settings-save:{...,"gfx":{...}}
  -> clean_base labfpsget: JSON.parse -> gfx
  -> labGfx.apply(gfx) -> applyGfx() -> kbmSync(gfx)
       -> labKbm.applySettings(gfx)   （keyboard_mouse / 灵敏度 / 反转 / kbm_<action>）
       -> keyboard_mouse===1 且未启动: labKbm.boot({settings:gfx,enable:true})
       -> keyboard_mouse!==1 且已启动: labKbm.stop()
```

页面不直接碰 `labKbm`，也不在设置页里注入任何原生 hook；失败只写一条 `wzm-gfx {kbm:…}` 日志。

### 8.4 设备验证（设置页这一层）

1. 装新包进大厅 → 打开菜单里的设置页：左栏应有 8 个页签，「键鼠」「键位」在「高级」之后。
2. 键鼠页：确认 4 行都在；「启用键鼠」点「开」→ 日志只应出现一次 `wzm-gfx {kbm:'parked'}`
   （停用状态：框架在、不挂 hook）。手动 `globalThis.labKbmForce=true` 后再开才会出现
   `wzm-kbm {msg:'keyboard+mouse armed',hooks:7}`，CModule 失败则是 `{kbm:'boot-failed',why:'cmodule-failed: …'}`。
3. 键位页：点「开火」13 次应依次经过 Mouse2…None，再点回 Mouse1；杀掉进程重开设置页，
   `开火` 应仍是上次选中的键（gfx 持久化 + 冷启动回灌）。
4. 关掉「启用键鼠」→ 日志 `keyboard+mouse off`；对局里键鼠不再驱动角色（hook 已 detach）。
5. 灵敏度 / 瞄准倍率：改 0.5 后进对局，鼠标同样距离的转角应约为 1.0 时的一半（`kdeg=0.022*4.5*sens`）。

---

## 9. 为什么停用（2026-12-13 22:0x，设备实测 + 静态复核）

### 9.1 现象

OnePlus 9（无手柄），包内 `labkbm` 显式开启后进对局：

```
{"t":12169,"event":"wzm-kbm","msg":"keyboard+mouse armed","img":"0x70250b0000","hooks":7}
{"t":136235,"event":"match-start","r":"local-play:started:true:nil"}
{"t":146170,"event":"boot-ready","r":"boot-ok:in-match"}
{"t":165668,"event":"wzm-kbm","msg":"keyboard+mouse playing (controller merge, 1:1 look)"}
```

`playing` 是 `push()` 算出来的（`on && used && labInMatch`），说明 JS 侧一切就绪：键事件到了钩子、
`km.on` 写成了 1。**但整局 80 s 里 `0x2afc904` 的 `onLeave` 一次都没执行**（当时加的 `pad-hit`
探针一行没出），所以 `kbm_pad_leave` 从未把键鼠合并进 `img+0xd7ec740`，角色自然不动。

### 9.2 静态复核（对 `ref/libs/libgame.so`，capstone）

poll `0x25f41c0` 的结构（这次逐条解开，和上游注释一致）：

```
0x25f41dc  bl  0x2afc904          ; 先把 Paddleboat 控制器 0 搬进 d7ec740（无条件，函数最开头）
0x25f4234  bl  0x4891c3c          ; Paddleboat 是否已初始化
0x25f4238  tbz w0,#0 -> 退出
0x25f4240  bl  0x4891c68          ; = b 0x4893c38（同一函数的 thunk，LR 仍是 0x25f4244）
0x25f4244  sub w8,w0,#1 / cmp #1 / b.hi 退出    ; 只接受返回值 1 或 2
0x25f4258  … 0x2afc210(0, 0x40000000+idx) 读摇杆（= *(float*)(d7ec740+0x54+idx*4)）
0x25f42d0  … 0x2afc16c                    读扳机
0x25f4304  … 0x205b2e0(0, axis, val, t)   注入引擎输入的轴
0x25f4394  … 0x205d928(0, bit, val, t)    注入引擎输入的按钮
```

`0x2afc904` 只有一个调用者（`0x25f41dc`）；poll 有 4 个调用者（`0xf4ea8c`、`0x144916c`、`0x2097bc4`、
`0x43df79c`），每个前面都有「本地客户端 / 输入有效」的判断。

### 9.3 判读

- 合并的落点是对的：`0x2afc230` 读 `d7ec740+0x3c`（当前按钮）、`0x2afc210` 读 `+0x54/+0x58`
  （左摇杆），正是 `kbm.c` 写的三个字段；`0x2afc904` 自己把 `+0x08` 的原始掩码滚到 `+0x3c/+0x40`、
  把 `+0x0c` 的扳机归一后写到 `+0x44/+0x48`，与 C 的偏移表一致（static，逐条对上）。
- 所以「写了没人读」不是偏移错，而是**引擎根本没走这条 poll**：`pad-hit` 零次 = `0x2afc904` 零次。
- 上游那份在对局里能用的样本是有实体手柄的机器（`kbm.c` 注释里写着 tested on the Retroid），
  Paddleboat 有 controller 0、poll 本来每帧都跑；我们这台没有手柄，poll 在更上层就被跳过了，
  `kbm_stat_leave` 那个「返回 1 假装已连接」的补丁根本轮不到执行。

结论（当时）：这条路要能走，得先让引擎在有手柄/没手柄两种情况下都执行 poll。上游 1930 版补上了
这个缺口（在 `IsControllerConnected` 的返回点回答「已连接」，poll 的上层调用者因此放行）；§10 是
重新启用后的实现与复验清单。

失败回滚：把「启用键鼠」关掉并重进大厅即可（`stop()` 拆 hook）；设置页本身不影响其它设置项。

## 10. 重新启用（2026-12-14，build 202612132246）

### 10.1 这次多出来的三个 hook（全部 static 复核，C 侧原样移植）

| 地址 | 谁 | 干什么 | 证据 |
|---|---|---|---|
| `0x4893c38` | `kbm_stat_enter/leave` | 只对两个返回点放行：poll 的 `0x25f4244`、`IsControllerConnected` 的 `0x25f321c`；`km.on && device==0 && 返回值!=1` 时回答 1 | static（两个调用点的 LR）+ 上游 runtime |
| `0x25f31fc` | 不 hook，只借返回地址 | 它先 `bl 0x4891c3c` 判 Paddleboat，再经 veneer `0x4891c68` 取状态，状态 1/2 才算连接（`sub #1 / cmp #2 / cset lo`） | static |
| `0x139eb70` | `kbm_type_enter/leave` | 输入类型（2=手柄 / 1=触摸 / 4=待启用）；`km.on` 时 controller 0 一律回答 2，命令构造器才走手柄路径 | static（函数体返 2/1/4）+ 上游 runtime |
| `0x1f6e05c` | `kbm_key_enter/leave` | 按键提示文字；仍默认关（`kbm_prompts=0`），打开后只影响提示字符串 | 地址 static / 语义上游 runtime |

另外两处小改动：`0x4893c38` 的返回值替换只在这些点生效，菜单/连接回调仍看到真实状态；
鼠标事件在拿不到相对轴时回退到绝对坐标求差（老 Android / 注入事件），`SOURCE_MOUSE_RELATIVE`
则把 x/y 直接当位移。

### 10.2 设备复验（需人启动游戏后执行）

1. 设置 → 键鼠 → 启用键鼠 = 开；回大厅，再进一局（`km.on` 只在 `labInMatch` 时置 1）。
2. 日志应出现：`wzm-kbm {msg:'keyboard+mouse armed', hooks:9}`（§12 加失焦钩子后），随后一次
   `keyboard+mouse playing (controller merge, 1:1 look)`。
3. `python tools/lab.py send` 跑一段诊断 JS，读 `labKbm.status()`：
   `nMerge`（`0x2afc904` 执行次数）应每帧增长、`nStat`/`nType` 也应增长；
   若 `nMerge` 仍为 0，说明 poll 的上层调用者另有闸门，把 `nStat/nType` 与 `gameType` 一起记下来再查。
4. 键位：WASD 移动、左键开火、右键开镜、Space 跳、Shift 冲刺、R 换弹、Esc 菜单；
   鼠标转视角应 1:1（灵敏度 1.0 = 0.1 度/count）。退出对局/关掉设置项后 hook 全拆（`stop()`）。
5. 已知缺口（不影响本项验收）：游戏自己的菜单里鼠标不当手指（要用上游的合成 MotionEvent），
   对局内按键捕获未移植。指针捕获与光标隐藏已于 2026-12-15 移植，见 §11。

## 11. 指针捕获与光标隐藏（2026-12-15，上游 build 202612150935）

上游在 build 202612132246 之后加了 `[kbmcap]/[kbmcap3]/[kbmcap4]`：对局内请求 Android 的
pointer capture，系统隐藏光标并只送相对位移（上游 Galaxy A15 无相对轴鼠标此前会在屏幕边缘
触发 One UI 任务栏/通知栏，游戏窗口被切走）。本次只移植这组机制，其它上游新功能未引入。

- `wzm.KbmCapture` 用上游同一份 772 字节 dex（`KBCAP_DEX`，min-api 26），在游戏进程内以
  `InMemoryDexClassLoader` 加载；`RegisterNatives` 把 `onCapturedPointer(View,MotionEvent)`
  绑到 CModule 的 `NativeCallback`。`tests/python/test_kbm.py` 会校验 dex 头/长度。
- activity 对象来自被 hook 的 GameActivity JNI 原生入口的 arg1；`keepTarget()` 保存
  `NewGlobalRef`，按照 handle 变化更新。焦点 view 优先取 `decorView.findFocus()`；无焦点时
  把 decor view 设为可聚焦并 `requestFocus()`，否则捕获后系统没有可投递的焦点 view。
- 进入对局（`S.active && hide`）时 `requestPointerCapture()`；退出（菜单/释放鼠标/停用）时
  `releasePointerCapture()`。未捕获成功时用 `PointerIcon.getSystemIcon(TYPE_NULL)` 隐藏光标，
  捕获成功时保持 `TYPE_ARROW`（捕获本身已隐藏，退出时立刻能看见箭头）。
- 捕获事件只调用 `kbCaptured(env, ev)` → 复用 `onMotion(env, ev, true)`；源为
  SOURCE_MOUSE_RELATIVE 时用相对轴/ x-y 位移，不改动原有绝对坐标回退。
- 安全阀：请求后 2.5 s 没有收到捕获位移就释放，下一次鼠标移动再试；连续 3 次才本进程停用
  捕获（退回只隐藏光标），不会把光标永久留在捕获态。
- 生命周期：`stop()` 通过 `envNow()` 释放捕获并恢复箭头；`KBCAP`/`NativeCallback`/dex 内存
  保持全局引用，避免被 JIT GC 回收。
- 热路径：activity handle 比较用 `NativePointer.equals`（没有 `equals` 时退回字符串），不因
  每个鼠标事件构造字符串；`PointerIcon` 的 JNI 段单独 catch，异常只记最多 5 条
  `pointerCapture` 日志，不会把键盘/鼠标输入回调打断。

证据等级：

- **static**：上游 `js[kbmcap]` 源码、dex 基64/Runtime 字节、JNI 函数表下标（公开 ABI）。
- **runtime（本机 2026-12-15，OnePlus LE2110 / Android 15）**：注入 SOURCE_MOUSE MotionEvent
  后 Android `InputDispatcher` 记录 `Request to enable Pointer Capture from: …MainActivity`；
  应用日志依次出现 `pointer capture ready`、`pointer captured (match)`；无真实鼠标时 2.5 s
  超时日志与释放路径均正常，游戏进程保持存活。真实鼠标捕获位移（隐藏光标、边缘不再卡住）
  需由持有物理鼠标的测试者做最终确认；本机测试时没有 USB 鼠标。

---

## 12. 热插拔 / 失焦 / 启停竞态加固（2026-12-17）

调查见 [reverse/findings/kbm-661-20261217.md](../../reverse/findings/kbm-661-20261217.md)。这轮没有新的
设备 runtime 证据；下面按 static 根因做最小修，不宣称已经让实体键盘热插拔验收通过。

- **清陈旧输入态**：新增 clearHeld/resetInput。窗口失焦（新挂 onWindowFocusChangedNative
  0x48a8058，ABI 已登记；(JZ)V，取 args[3]）、ACTION_CANCEL（act===3）、键盘/鼠标 deviceId
  变化、stop()/install() 都清 held/until/wheel/abs/used；stop() 与 install() 还把 msx/msy 归零
  （C 侧 cx/cy 在新 KM 里本来就是 0）。这修的是「按住 Alt 时拔键盘，Android 不补 keyup，
  hasFree 永真 → active 永假 → 重插后全部键鼠都没反应」以及 W 卡住等静态路径。
- **window focus hook**：count 8 → 9；JNI 签名来自 GameActivity 的 JNINativeMethod 表（static）。
  失焦后 push() 立即把 km.on 写 0，不等下一次 100ms 节拍。
- **kbmSync 合并**：同一轮多次 settings-save 只留一个 setTimeout；timer 里重读 status 的
  armed 与最新 cfg 对账，按最终意图 boot 或 stop，并使用最新 gfx。之前 armed 时 0→1 会先排
  stop 后看旧 armed 不排 boot，最终设置是开但 off（beta5 日志连续 10 次 off 的静态解释）。
  stop() 已 off 时直接返回，不再重复 log。
- **labInMatch**：只接受 local-play:started:true 前缀；旧代码 started:false:<err> 也把
  labInMatch 置 1，会让失败开局后仍把键盘/鼠标视为对局内。
- **指针捕获**：hasPointerCapture() 每 1s（只在 want===on 时）核对一次；系统收回捕获就把
  again 拉回 true 重新 request；每次请求清 KBCAP.ok 以重新挂 2.5s 安全阀，install() 清
  off/miss/fail。原始 2.5s 阀只在首次有效，之后丢了也永不恢复。
- **未改的已知缺口**：source 过滤仍要求 SOURCE_KEYBOARD 且非 SOURCE_GAMEPAD（复合键盘 hypothesis）；
  attach 仍放行原 JNI 返回值（不是 replace，双触发未验）；没有 onPointerCaptureChange。
  需要实体键盘/鼠标 A/B：按住 Alt 拔插；按住 W 拔；对局内快速开关键鼠；Home/通知栏再回来。
