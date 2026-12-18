# BR-INFIL-PORT · 战区进场场景 dvar（引擎注册路线）

> 日期：2026-12-13。只读分析 + `src/js/br_infil.js` / `abi/3.10-cn.json` / 本文件。
> 没有改 `reverse/`、没有改 Lua、没有写设备文件、没有启动游戏。

## 0. 结论与用户目标

- 进场的**场景选择**已改为调用引擎自己的 dvar 注册/设值函数：字符串 `2f5821f46995d1e2`、
  legacy int `0c4a4576c5ca4960`。节点由引擎静态池分配，不再使用 `Memory.alloc` 假节点。
- 默认开启仅用于**测试包**；`ac130_v0` / `chopper` 是否真的在 3.10 CN 两图播放、legacy=1 是否
  真的纠正 C130 环绕镜头，仍缺 runtime 证据，必须由用户真机验证。
- **出场/撤离动画没有单独移植**：最新上游没有这个接口；本轮只识别来源（§6），不声称完成。

## 1. 上游证据（static）

`work/tmp/otherwzm-202612111130/js.js:807-872`：

- `br_infils_common.gsc` 从脚本字符串 dvar `2f5821f46995d1e2` 选场景；未设 = `ac130`（WZM 无模型，黑屏）。
- `chopper` = Mi-8 场景（进场视频、机舱小队、编队飞越；都在 Rebirth/Verdansk zone 里）。
- 佛丹斯克 = `ac130_v0`（C130 redux；模型只在 `mp_mgl_verdansk_base`）+ legacy int
  `0c4a4576c5ca4960 = 1`（否则环绕镜头倒）。
- 上游 `infilMap(map)` 在起图命令里先于 `lab310CreateMatch()` 调用（js:3451）。
- 最新上游 **没有** camera/outro/exfil 代码（`camera`/`outro`/`exfil` 命中 0）；
  它只写 dvar，场景动画由游戏自己的 GSC/zone 资产播放。

## 2. 引擎 dvar 节点模型（static，capstone）

| 项 | 地址/字段 | 证据 |
|---|---|---|
| 桶表 | `img+0x626ccd8`，`0x36fc` 桶 | ABI `dvar_bucket_table` |
| 活动/空闲数组 | `img+0x62543d0`，`0x30e0` 项 | ABI `dvar_node_array`；`0x1440944-0x14409a0` 填池指针 |
| 活动节点数 | `img+0x62543a8` | ABI `dvar_node_count`；`0x143c9cc` / `0x143e0c8` |
| 节点池 | `img+0x62884b8`，`0x30e0 × 0x58` | `0x1440928-0x14409c4` |
| 注册 | `0x143e060` 取 `array[count]`，拷 0x58 记录，挂桶，`count++` | static |
| 释放 | `0x143cea8` 摘桶、在 `array[0..count)` swap-remove、减 count、释放字符串、清零节点 | static |
| 关机 | `0x143c8d0` 遍历 `array[0..count)` 释放字符串，`count=0`，`memset(桶表,0,0x1b7e0)` | static |
| 池清理 | `0x143d170` 只遍历静态池 `0x62884b8` | static |

结论：**引擎只管理池/数组里的节点**。`0x143cea8` 对“不在数组里的节点”仍会执行
`0x143cf68` 的 `sub w9,w9,#1; str w9,[0x62543a8]`，即错误减计数；因此本轮改为
让引擎注册真实池节点，不再手造 bucket-only 节点。

## 3. 注册/设值函数（全部 static 验证）

### 3.1 字符串 get-or-register `0x1440590`

- 签名（寄存器级）：`void* f(void* unused, uint64 hash, const char* def)`。
  - `0x14405b4 mov x19,x2`、`0x14405b8 mov x21,x1`；函数从不读 x0；调用点 `mov w0,wzr`。
  - 返回 `x0 = dvar 节点`（`0x14406f0 mov x0,x20` / `0x1440874 mov x0,x21`）。
- 找不到时注册：`0x144064c mov w2,#0x100`、`0x1440650 mov w1,#0xa`、
  `0x1440654 movk w2,#8,lsl#16`、`0x1440658 mov x0,x21`、`0x144065c mov x3,x19`、
  `0x1440668 bl 0x143de28`。即 **type=0x0a、flags=0x00080100、默认串=x2**。
- `0x143de28 -> 0x143dd18` 把 flags 写到 `+0x10`（`str w3,[x0,#0x10]`），所以
  `+0x10=0, +0x11=1, +0x12=8, +0x13=0`；`+0x15` 写 type，`+0x14` 写 level。
- `+0x12=8` 因此是**真实脚本字符串注册路径的 static 事实**，不再是 hypothesis。

### 3.2 字符串设值 `0x143f1b0`

- 签名：`void f(void* node, const char* value, int flags)`。
  - `0x143f1d0 mov x2,x1`、`0x143f1d4 mov x20,x0`、`0x143f1cc mov w19,w2`。
- 内部：`0x484c328` 拷串到栈 → `0x143d68c` 转成 dvar 类型 → `0x143b1a8` 应用。
- 脚本设置路径 `0x4787d04`：`mov w2,#1; mov x0,x20; bl 0x143f1b0`，即 **flags=1**。

### 3.3 int 注册/更新 `0x143e398`

- 签名：`void* f(uint64 hash, int value, int min, int max, int flags)`。
  - `0x143e398 mov w8,w1`（value）、`0x143e39c mov w5,w2`（min）、`0x143e3a0 bfi x5,x3,#0x20,#0x20`（max）、
    `0x143e3a4 mov w1,#5`（type）、`0x143e3a8 mov w2,w4`（flags）、`0x143e3ac mov x3,x8`（value），
    `0x143e3b0 b 0x143de28`。
- 脚本 int 路径 `0x4787a24` 的实参：`mov w4,#0x100` + `movk w4,#8,lsl#16`（flags=0x80100）、
  `mov w1,w0`（value）、`mov w2,#-0xffffffff80000000`（min=0x80000000）、
  `mov w3,#0x7fffffff`（max）、`mov x0,x23`（hash）、`bl 0x143e398`。
- `x5` 被包装器覆盖；`x6` 会进记录 `+0x20`，该字段在这条路径未使用（引擎自己的调用也不设置它），
  与上游抓到的 int 模板 `+0x20=0x1bbda` 一致，属于无关字段。
- 因此 legacy int 的注册参数为：`hash=0x0c4a4576c5ca4960, value=0, min=0x80000000, max=0x7fffffff, flags=0x00080100`。

### 3.4 int 设值 `0x143e700`（openwzm 符号 `dvar_set_int_raw`）

- 签名：`void f(void* node, int value, int flags)`。
  - `0x143e720 mov x20,x0`、`0x143e738 mov w19,w2`、`0x143e748 mov w3,w1`；尾部 `0x143e7f4 bl 0x143b1a8`。
- 脚本设置路径 `0x4787cd8`：`mov w2,#1; mov x0,x20; bl 0x143e700`，即 **flags=1**。

### 3.5 就绪判据

- `0x14408e0` 的 dvar 初始化把 `0x6413140+2` 置 1（`0x1440908`），并把 `0x62543d0` 数组按
  `0x30e0` 项填池指针（`0x1440944-0x14409a0`）；关机 `0x143cafc` 把 `+2` 置 0。
- `br_infil.js` 检查 `0x6413140+2 == 1`、数组头 `0x62543d0` 和尾 `0x62543d0+0x30df*8` 都非空；
  泵与初始化同线程，不会在初始化中途重入。未就绪时每拍只重试这个检查，不调用引擎函数。

## 4. br_infil.js 的结构

- 模块只定义一次（泵每拍重执行，状态留在闭包）。
- 默认 `labBrInfilOn=true`（测试包）；`/sdcard/Android/media/com.activision.callofduty.wzm310x/labinfil.txt`
  可写 `off` / `auto` / 固定场景名覆盖（文件只在第一次 pump 读一次）。
- `pump()`：读文件覆盖 -> 就绪检查 -> 用 `0x1440590` / `0x143e398` 取/注册真实池节点
  （已存在同 hash 节点则直接采用；类型不符则停止）。
- `tick(map)`：起图那一拍在基线 `lab310CreateMatch()` 之前执行 `refresh()`（节点掉链/被重注册则重取），
  然后 auto 模式：`verdansk` -> `ac130_v0` + legacy 1；其它 -> `chopper` + legacy 0。
  固定模式：场景名 + `ac130_v0` 时 legacy 1，否则 0。
- 失败只记 `br-infil` / `br-infil-match` 日志并停止该模块，不挡泵、不挡起图。

## 5. ABI

`abi/3.10-cn.json` 新增 4 个 func 条目（首字 sig 已由 capstone 核对）：

| name | offset | sig | proto |
|---|---|---|---|
| `dvar_script_string_get_or_register` | `0x1440590` | `0xa9bc7bfd` | `void* (void* unused, uint64 hash, const char* def)` |
| `dvar_script_string_set` | `0x143f1b0` | `0xa9bd7bfd` | `void (void* node, const char* value, int flags)` |
| `dvar_register_int` | `0x143e398` | `0x2a0103e8` | `void* (uint64 hash, int value, int min, int max, int flags)` |
| `dvar_set_int_raw` | `0x143e700` | `0xd10183ff` | `void (void* node, int value, int flags)` |

另新增 data 条目 `dvar_init_word`（`0x6413140`，`+2` 字节为初始化标志）。
`python tests/abi/verify_offsets.py` -> `{"ok": true, "checked": 53, "bss": 6, "fail": []}`。

两个 dvar 名字 hash（`2f58…` / `0c4a…`）是 **hash，不是内存偏移**，没有写进 ABI 的 `offset`；
它们已在 `reverse/findings/BR-C-OFFSETS.md §1.4` 有 static 负结论（libgame 里 0 命中）。

## 6. 出场动画源（只识别，不实现）

**不是上游 GSC 脚本资产。** 最新上游包（`work/tmp/otherwzm-202612111130`）只有
`js.js` / `defaultLua.txt` / `gfx.txt` / `notes.txt` 等文本，没有 `.gsc`；
`js.js:807-814` 明确说场景由 `br_infils_common.gsc` 选、Mi-8/C130 的视频/机舱/编队飞越在
Rebirth/Verdansk **zone 资产**里，`ac130_v0` 模型只在 `mp_mgl_verdansk_base`。
因此入场/出场序列的来源是**游戏自身的 GSC + zone 资产**；上游 JS 只写 dvar。
上游没有独立的 exfil/outro 接口，本轮也没有移植出场镜头。

## 7. 仍缺的 runtime 证据 / 测试包

1. `ac130_v0` + legacy=1 是否在 3.10 CN 佛丹斯克真的播放正向 C130 环绕镜头。
2. `chopper` 是否在重生岛/佛丹斯克按预期播放 Mi-8 场景。
3. 起图前写入是否早于 GSC 读取（本实现启动第一拍注册、起图前设值；static 上合理，未真机确认）。
4. 关机/重开/换图后节点是否被引擎重置；`refresh()` 会重取。

测试包步骤（人工，不在本会话执行）：

```bash
python tools/check.py
python tools/pack.py --splits-only        # 或按发布流程打完整 apks
# 用户安装后：先不写 labinfil.txt（默认 auto）；进佛丹斯克/重生岛本地 BR 各一局
# 日志：br-infil {scene:chopper,...} / br-infil-match {scene:ac130_v0,legacy:1}
python tools/lab.py code "(()=>{const s=globalThis.labBrInfil.state();return JSON.stringify({s:s,infil:globalThis.labBrInfil.find(),legacy:globalThis.labBrInfil.find('0c4a4576c5ca4960',3544)});})()"
```

若要回滚：`labinfil.txt` 写 `off`（不写文件则默认 auto，需重新打包/改默认）。

## 8. 证据等级

| 项 | 等级 | 说明 |
|---|---|---|
| 注册/设值函数地址、签名、参数 | static | capstone + calls.csv；见 §3 |
| `+0x12=8` / flags=0x80100 | static | 0x144064c-0x1440668 -> 0x143dd18 `str w3,[+0x10]` |
| 节点池/数组/注册/释放/关机 | static | 0x14408e0 / 0x143e060 / 0x143cea8 / 0x143c8d0 |
| 场景名/按图切换 | static（上游） | js.js:807-829 |
| 两图实际播放 | **缺 runtime** | 测试包验证 |
| 出场/撤离 | **未实现** | 上游无接口；来源见 §6 |

## 9. 复现（只读）

```bash
python - <<'PY'
from capstone import *
D=open('ref/libs/libgame.so','rb').read()
def fo(va): return va-0x1000
for va,n in [(0x1440640,0x40),(0x143dd18,0x100),(0x143e398,0x20),(0x143e700,0x110)]:
    print('====',hex(va))
    for i in Cs(CS_ARCH_ARM64,CS_MODE_ARM).disasm(D[fo(va):fo(va)+n],va):
        print(hex(i.address), i.mnemonic, i.op_str)
PY
```
