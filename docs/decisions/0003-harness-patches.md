# 0003 · 基线源补丁（harness source patch）：唯一受控的「基线 IIFE 局部函数」改法

> 2026-12-18：配装存储已从 v2 树回退为 otherwzm records；§1–§2 的 `equip-setpath-parent-value` 与 v2 `setPath` 已删除，见 §16。其余补丁仍有效。

日期：2026-12-13　状态：已接入 `tools/clean_base.py` 与门禁（9 条 baseline source patch）　关联：[0002](0002-v6-layout.md)、[BUILD-CLEAN](../BUILD-CLEAN.md)

## 背景

v1–v6 的构建基线一路换，`clean_base` 最终只保留四个受控区域：`const defaultLua`、
`const LAB_PAGE_LUA`、GFX 白名单追加、`/* GENERATED:<name> */` 块。前三个是字面量替换，
第四个只能插在泵的消息分派里——**作用域里拿不到基线 IIFE 的局部函数**。

配装存储 v2 的 `setPath` 就是这样一个局部函数（`unpacked/harness/baseline.js:1239-1256`，
在 `(()=>{ ... })()` 里）。它把路径上的标量父节点扩成对象时，原值被直接覆盖：

```js
// before（基线原文，节选）
let nxt=node[k];
if(!nxt||typeof nxt!=='object'){if(leaves>=MAX_LEAVES)return false;nxt=node[k]=Object.create(null);}
```

后果（用真实基线函数在 Node 24 离线执行，不是镜像实现）：先 `setPath(1,null,['a'],0)`，
再 `setPath(1,null,['a','b'],7)`，树变成 `{a:{b:7}}`——`a` 的 0 消失；`walk` 重放只剩
`a.b=7`；`leaves` 仍然是 2（一个值丢了却仍按两个值计数）。0 / `false` / `''` 三种标量父值
都会触发（见 §5 的 A–D）。用户可见后果（配装里父槽位回默认）在设备上尚未验证，标 hypothesis。

把 `setPath` 整段抄进 `/* GENERATED:... */` 块是不允许的：那是镜像实现，两份必然分叉，
而且泵的作用域/每拍执行模型也不对。**所以需要一层极小的「基线源补丁」：只对基线原文做
精确文本替换，可逆、可枚举、可拒绝。**

## 决定

1. 新增 `tools/harness_patches.py` + 单一 registry `src/harness/patches.json`；
   `apply(js)` 只把 registry 里**逐字节精确的 before** 替换成 after 一次，`restore(js)` 是它的逆。
2. 只登记一个补丁 `equip-setpath-parent-value`；before 逐字节等于
   `unpacked/harness/baseline.js:1239-1256`（605 字符，sha256 `b2dd7c32…`），
   after 706 字符，sha256 `7923dc64…`，净增 101 字节。
3. after 只改 `setPath` 的中间循环：`nxt===undefined||nxt===null` 才走新建节点；标量
   （含 0 / false / 空串）一律扩成 `Object.create(null)` 并把原值移进 `$v`，置
   `luaDirty=true`；**转换不查 leaves 预算**，只有末尾插入新子叶时由原有的
   `leaves>=MAX_LEAVES` 分支管。重放顺序仍是父先子后。
4. registry 只读一次（import 时 `PATCHES = load()`）；`apply/restore` 是纯函数，
   不读环境、不写文件、不碰设备。
5. 复核锁：`tools/harness_patches.py` 的 `REVIEWED` 钉住每个 id 的 before/after sha256；
   registry 里出现未复核 id、摘要漂移、结构不对、多补丁文本互相包含 → `PatchError`。
6. **不扩大任意补丁白名单**：新增补丁必须同时改 registry、`REVIEWED`、
   `tests/python/test_harness_patches.py`、本文档四处，并重新审；单独往 JSON 加一条不生效。

## 新增的文件（只有这四个）

| 文件 | 作用 |
|---|---|
| `tools/harness_patches.py` | 纯函数 `apply/restore/ids/describe/load`、`PatchError`、`REVIEWED` 摘要锁 |
| `src/harness/patches.json` | 唯一 registry：id / reason / evidence{source,before,after} |
| `tests/python/test_harness_patches.py` | 真实片段、幂等、污染拒绝、restore 相等、Node A–I 行为矩阵 |
| `docs/decisions/0003-harness-patches.md` | 本文档（决定 + 接线 + 验证） |

没有改 `tools/clean_base.py` / `tools/pack.py` / `tools/paths.py` / `src/js/*` / `generated/` /
`ref/` / `reverse/`；registry 路径暂写在 `tools/harness_patches.py` 的 `REGISTRY_REL` 里
（本次只许新增四个文件；要收进路径契约是后续单独的一处改动）。`clean_base` 的接线由 lead 按 §4 做。

## 1. patch 定义（registry 摘要）

```json
{
  "id": "equip-setpath-parent-value",
  "reason": "setPath 用 !nxt 把 0/false/空串当缺失节点，标量父值被覆盖丢弃……",
  "evidence": {
    "source": "unpacked/harness/baseline.js:1239-1256",
    "before": "…605 字符，未改基线原文…",
    "after": "…706 字符，见下…"
  }
}
```

after 把中间循环拆成两条路径（完整文本在 registry；before 的其余行原样保留）：

```js
   if(nxt===undefined||nxt===null){
    nxt=node[k]=Object.create(null);
   }else if(typeof nxt!=='object'){
    const prev=nxt;
    nxt=node[k]=Object.create(null);
    nxt['$v']=prev;luaDirty=true;
   }
   node=nxt;
```

为什么这样是完整的：

- 只有 `undefined` / `null` 才走「新建节点」；`0` / `false` / `''` 是有效标量，绝不能再用
  `!nxt` 判空（那会把它们当缺失节点直接覆盖）——这与 `src/lua/lab_boot.lua:556` 的
  `if nx~=nil then nx={["$v"]=nx} else nx={} end` 是同一契约；
- 标量转换没有 leaves 预算检查：父值本来就是一个已计数的叶子，扩成 `$v` 只是换形状；
  预算只在末尾 `if(cur===undefined){if(leaves>=MAX_LEAVES)return false;leaves++;}` 管
  真正的新子叶。capacity 下转换仍会发生，末尾拒绝新叶时返回 false（见 H）；
- `nodeLua`（baseline.js:1303-1312）与 `walk`（1257-1268）都先处理 `$v` 再处理子节点，
  所以父值重放顺序仍是「父先子后」；
- 树形状变了必须 `luaDirty=true`，否则 `bootLua()` 会继续返回旧字面量。

## 2. 函数契约

```python
import harness_patches as hp

hp.PATCHES          # import 时读一次 registry 的 tuple（之后不再碰磁盘）
hp.ids()            # ['equip-setpath-parent-value']
hp.describe()       # manifest 用：id/reason/source/before_sha256/after_sha256/chars
hp.apply(js)        # before -> after；已打过原样返回；其余状态一律 PatchError
hp.restore(js)      # after -> before；已经是 before 原样返回；用于受控区域对比
hp.load(path)       # 只给测试/换 registry 用；常规路径不要传 path
```

`apply` / `restore` 的判定（每个补丁独立）：

| before 次数 | after 次数 | apply | restore |
|---|---|---|---|
| 0 | 0 | `PatchError`：未打补丁或文本漂移 | `PatchError`：无法还原 |
| 0 | 1 | 原样返回（幂等） | 换回 before（精确一次） |
| 1 | 0 | 换成 after（精确一次） | 原样返回（幂等） |
| 1 | 1 | `PatchError`：半打/污染 | `PatchError`：半还原/污染 |
| >1 | 任意 | `PatchError`：多个 before | `PatchError`：多个 before |
| 0 | >1 | `PatchError`：多个 after | `PatchError`：多个 after |

`PatchError` 一律向上抛；接线处**不许** try/catch 成「跳过补丁」或「降级继续」。

## 3. 为什么 restore 能证明「受控区域之外逐字节不变」

`check_assembled` 的「受控区域还原」原来比较：

```python
mask_controlled(prod_js, gfx_extra) == mask_controlled(base_js, '')
```

patch 落在基线函数里，不在 GENERATED 块里，mask 掉受控区域后两边仍差这 101 字节。
接法是把**两边都先 restore 再比**：

```python
a = hp.restore(mask_controlled(js, gfx_extra))
b = hp.restore(mask_controlled(base_js, ''))
add('受控区域还原', a == b, ...)
```

`hp.restore(base_js)` 是幂等的（base 里是 before），所以等号意味着：
**产出 = 基线 + 四个受控区域 + 唯一 registry 里的精确补丁**，没有第五种差异。

## 4. lead 接线：`tools/clean_base.py` 四处 + 既有测试的 fixture 选择

### 4.1 import（现在 :33-35）

```python
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import paths  # noqa: E402  路径只认 tools/paths.py
import harness_patches as hp  # noqa: E402  唯一基线源补丁 registry
```

### 4.2 `assemble_harness()`：拼完块之后 apply（现在 :577-590）

```python
def assemble_harness(base_js, body, page, gfx_extra='', with_js=True, probe=False,
                     oldmap=False, brd=True, patches=hp.PATCHES):
    js = splice(base_js, 'defaultLua', body)
    js = splice(js, 'LAB_PAGE_LUA', page)
    js = splice_gfx(js, gfx_extra)
    js, made = splice_js(js, with_js=with_js, probe=probe, oldmap=oldmap, brd=brd)
    js = hp.apply(js, patches)  # <= 新增；纯函数，PatchError 直接上抛
    # 返回的 dict 里增加一项（check_assembled 要用同一份）：
    #   'patches': tuple(patches)
```

不要放进 `splice_js()` 里：那会多出一个 GENERATED 块，`check_assembled` 的允许集合、
`LABFIX_SHA256` 语义、`mask_controlled` 的正则都会被牵连。顺序放在 `splice_js` 之后最省事，
但只要在 `splice_gfx` 之后 apply 一次，结果相同。`patches=()` 是给**合成 fixture** 用的：
它们的最小基线里没有真实 `setPath`，显式传空表示「这份 fixture 不走生产补丁」；生产路径
（`cmd_check` / `cmd_lua`）不传，走默认 `hp.PATCHES`，所以基线漂移仍然当场 `PatchError`。

### 4.3 `check_assembled()`：受控区域对比 + 新增「源补丁」项（现在 :638-640）

```python
    patches = res.get('patches', hp.PATCHES)   # assemble_harness 的同一份
    a = hp.restore(mask_controlled(js, gfx_extra), patches)
    b = hp.restore(mask_controlled(base_js, ''), patches)
    add('受控区域还原', a == b, ...)

    try:
        ok = hp.apply(js, patches) == js and hp.apply(hp.restore(js, patches), patches) == js
        detail = ','.join(hp.ids())
    except hp.PatchError as e:
        ok, detail = False, str(e)
    add('源补丁', ok, detail)
```

别忘记把 :643-647 的幂等重拼也带上同一份：
`assemble_harness(js, body, page, gfx_extra, ..., patches=patches)`。
`mask_controlled` 的签名和行为**不动**：新参数只属于 `hp.restore` / `hp.apply`；
上面是 `hp.restore(mask_controlled(...), patches)`，不是 `mask_controlled(..., patches)`。
`hp.apply(js, patches) == js` 断言产出里每个补丁都恰好是 after 一次（再次 apply 无变化）；
`hp.apply(hp.restore(js, patches), patches) == js` 断言 restore 是精确逆。**不要**把 patch 写进
`mask_controlled`——那会把补丁藏起来，等于取消本检查。

### 4.4 `manifest()`：记录补丁摘要（现在 :692-703）

```python
        'gfx_extra_chars': len(gfx_extra), 'labfix_sha256': LABFIX_SHA256,
        'patches': hp.describe(),      # <= 新增；只放摘要，不放 605/706 字符原文
```

`tools/pack.py` 只核对 `harness_sha256` / `harness_bytes` / `blocks`，不需要改；
若想在对外的 `.manifest.json` 里也带补丁摘要，可另加一行 `'patches': man['patches']`，
但这不属于本模块的接线要求。

### 4.5 既有测试要跟着改（否则 lead 接完会红）

合成 fixture 里没有真实 `setPath`，不显式传 `patches=()` 会被 `hp.apply` 当成「文本漂移」
直接 `PatchError`（这正是我们要的严格性）。所以：

- `tests/python/test_clean_base.py` 的 `assemble()`：
  ```python
  args = dict(gfx_extra=EXTRA, with_js=True, probe=False, oldmap=False, patches=())
  ```
  以及 :112 的直接重拼：
  ```python
  again = C.assemble_harness(once, BODY, PAGE, EXTRA, patches=())
  ```
  其余用例不用改：`assemble()` 产出的 `res['patches']` 是空 tuple，
  `check_assembled` 跟着用空补丁，`test_controlled_regions_restore_to_base` 仍按原样比较。
- `tests/python/test_settings_runtime.py`：lead 已经把 `settings_runtime.js` 接进
  `clean_base`（`labgfx` 块），这个测试现在会实际执行。等源补丁接线后，`setUpClass` 与
  `test_idempotent` 的 `assemble_harness` 同样要加 `patches=()`；否则它的
  `test_controlled_regions_restore` 会因为合成 fixture 里没有 `setPath` 而在 setUpClass 就
  `PatchError`。

如果希望 `test_clean_base` 的小 fixture 也走一遍生产补丁，替代方案是把
`hp.PATCHES[0]['evidence']['before']` 拼进它的 `BASE`，并把 `test_controlled_regions_restore_to_base`
改成两边 `hp.restore(...)`；但 `patches=()` 更小、更明确，推荐用它。
其余 `test_clean_base` 用例（幂等、块集合、labfix、闸门计数、manifest 键）在补丁下仍然成立；
生产路径的幂等由 `hp.apply` 的 after-once 分支保证。

## 5. 测试证据（`tests/python/test_harness_patches.py`）

29 条，离线，只读 `unpacked/harness/baseline.js`：

- **真实片段**：before 逐字节 == `baseline.js:1239-1256`；文件 sha/字节数 == `clean_base` 的
  `BASE_HARNESS_SHA256` / `BASE_HARNESS_BYTES`；apply 只改 `[before]` 这一段，其余字节由
  `BASE[:i] + AFTER + BASE[i+len(BEFORE):]` 逐字节断言。
- **幂等**：`apply(apply(x)) == apply(x)`；在整份基线 harness 上验证。
- **污染拒绝**：无匹配、半匹配（before/after 各截一段）、before×2、after×2、before/after 同现、
  after 被篡改 → 全部 `PatchError`；registry 的未复核 id / 摘要漂移 / 重复 id / 坏字段 /
  空 reason / before==after / 互相嵌套 / 跨补丁包含 → 全部 `PatchError`。
- **恢复相等**：`restore(apply(base)) == base`、`restore(base) == base`、
  `apply(restore(apply(base))) == apply(base)`。
- **Node 行为矩阵 A–I**：把**真实 patched setPath** 连同真实依赖
  （`MAX_LEAVES` / `leaves` / `nodeFor` / `walk`）拼成脚本执行，不是 Python 重写语义。

| 片段 | 操作（真实 `setPath`） | 期望 |
|---|---|---|
| A | `a=0`，再 `a.b=7` | `a.$v===0`、`a.b===7`、leaves=2、`luaDirty=true`、重放 `a=0` 先于 `a.b=7` |
| B | `f=false`，再 `f.x=1` | `f.$v===false`、`f.x===1`、leaves=2、重放 `f=false` |
| C | `s=''`，再 `s.t='v'` | `s.$v===''`、`s.t==='v'`、leaves=2、重放空串仍在 |
| D | `d=0`，再 `d.e.f=1` | `d.$v===0`、`d.e.f===1`、leaves=2、重放 `d=0` |
| E | 先 `o.k=1`、再 `o.k2=2` | 已有对象父不写 `$v`；leaves=2 |
| F | `a=0`、`a.b=1`，再 `a=5` | `a.$v` 从 0 改 5；leaves 仍 2（不因对象父重复计数） |
| G | 全新 `n.m=0`；再把 `nullish=null` 扩成 `nullish.q=1` | 新对象无 `$v`；null 走新路径；leaves=2；重放两条 |
| H | `h=0` 后设 `leaves=MAX_LEAVES`，扩 `h.z`；再建深路径 `np.kid`；再写 `fresh` | 标量转换仍发生（`h.$v===0`、无 `z`）；新路径 `np` 按契约建出空对象；三次调用都返回 false（新叶被末尾预算拒绝）；leaves=MAX、`luaDirty=true`、重放 `h=0` |
| I | `i=0` 重复写同值 | 第二次返回 false；`luaDirty=false`；leaves=1 |

同一份真实基线（未打补丁）在 A–D 上的行为（测试同时断言，作为 patch 的存在理由）：
`a` 的键只有 `['b']`、重放只有 `a.b=7`、leaves 仍是 2。

## 6. 在本机当前源码上的模拟结果

用与 §4.2/4.3/4.4 相同的调用顺序，对当前 `src/` 跑了一遍（不写产物，只算文本）：

| 量 | 值 |
|---|---|
| 基线 harness | 336,106 B，sha256 `99c99deb726adf59…`（pin 未变） |
| 未打补丁的产出 | 695,201 B，sha256 `aa86ed951c0330dc…` |
| 打完补丁的产出 | **695,302 B（+101），sha256 `9c21c651942e65dd…`** |
| `mask_controlled` 原样比较 | 不等（差的正是这 101 B） |
| 两边 `restore` 后比较 | **相等** |
| 对已 patch 的产出再 assemble | 字节相同、`made` 全 False |
| `node --check` | 通过 |
| pump gate 计数（`labPumpGate`/`b.add(0x47ded18)`/`LAB_CTL`） | 1/2/10，与基线相同 |

这些数字是 2026-12-13 当前 `src/` 快照（此时 lead 已接 `settings_runtime.js`）；并行改动会让
总量继续变，只有 **+101 B 与 before/after 摘要** 是不变量。接线后以
`work/tmp/clean_check/manifest.json` 和 `unpacked/splits/.harness.json` 的实际值为准
（`BUILD-CLEAN.md` 里的旧尺寸也会随之下一次构建更新）。

## 7. 验证命令

```bash
python tests/python/test_harness_patches.py        # 本模块 29 条（离线）
python tests/python/test_clean_base.py             # 接完线后应仍全绿（fixture 选择见 §4.5）
python tools/check.py                              # 全门禁；FAIL 不许出包
python tools/clean_base.py check                   # 只看拼装；应打印受控区域还原 PASS + 源补丁 PASS
```

接线后人工核对三件事：

1. `work/tmp/clean_check/manifest.json` 有 `patches`，其中 `before_sha256`/`after_sha256`
   与 `tools/harness_patches.py` 的 `REVIEWED` 一致；
2. `unpacked/harness/current.js` 里 `setPath` 恰好出现一次 `$v=prev` 分支，且没有第二份
   `setPath` 实现；
3. `python tools/check.py` 输出 `RESULT PASS`。设备行为仍按 AGENTS §6 由人验证，本模块不装包。

## 8. 回滚

不做运行时开关（补丁是构建期源码语义）。要撤回就整组撤：删掉 §4 的接线 + 四个新文件，
重新跑 `python tools/check.py`。不要用环境变量或 try/catch 让它「有时不生效」——那样产物
会同时存在两种语义，正是这轮要收敛掉的东西。

## 9. 证据等级与边界

- `baseline.js:1239-1256` 原文、`after` 的行为矩阵：**静态 + 离线执行**（Node 24 直接跑
  真实基线/补丁函数）；不是设备 runtime。
- 「配装父槽位在真机上回默认」：**hypothesis**，需要人按 AGENTS §6 在设备上验证，本模块不碰设备。
- 不涉及偏移/原型，`abi/3.10-cn.json` 不改。
- 不做第二补丁；不碰 `generated/`、`ref/`、`reverse/`；不手工改 `unpacked/splits`。

## 10. 2026-12-16 追加：VM 重建后启动计数器锁死（v6.6.1）

startup 日志审计发现，同一地址重建 UI VM 时，基线只清 `labBootFn`/`labBootStr`，不清
`labPushN`：4 次 `boot-retry-lost` 后 `boot-push-throttled` 便永久不推引导体
（`reverse/crashes/logs/6.0.0-beta2/WZM-logs (25).txt` 有 `pump-lost` → 4 次
`boot-retry-lost` → throttle、之后没有 boot-ready 的现场）。本轮追加两条受控补丁：

| id | 位置 | after 摘要 | sha256 |
|---|---|---|---|
| `boot-retry-reset-counters` | baseline.js:3178 | 清 `labBootFn/labBootStr` 时同时清 `labPushN/labWaitN/labErrN` | before `e261f865…` → after `6295767c…` |
| `pump-lost-reset-vm` | baseline.js:3194-3196 | `labVmPtr=null` 让下一拍真正走新 VM 重置，并清三个计数器 | before `3ed6b7b8…` → after `25cd71f4…` |

原 `pump-lost` 里清的 `labVmSeen` 是死字段（比较直接用 `labVmPtr`），已确认不会触发
3123-3130 的重置分支；现在置空 `labVmPtr`。两条都经 `REVIEWED` 钉摘、`restore` 可逐字节还原；
`test_harness_patches.py` 增加一条计数/回滚断言，并把原有单补丁断言改成三条 id。
证据等级：baseline 原文 static；现场 throttle 日志 runtime；除此之外不宣称已在设备复验。


## 11. 2026-12-17 追加：无限弹药只写枪械槽（v6.6.1）

`combat-ammo-firearms-only`：6.6.0 的无限弹药循环把 15 个 `readU16()!=0` 的槽 `+0x64` 一律写 999，
不区分枪械和物品；战区中会把护甲板等物品计数刷满，导致无法拾取。after 引入同一 libgame 的
`weaponClass 0x46c5720`（与基线 `firearmClasses={1..6}` / `isFirearm` 同源），仅对 1..6 类
枪械槽写 999。补丁原文 1108 → 1218 B；before `1aaa99e9…` → after `f4696ff4…`。
证据：baseline `3269-3334` 原文 static；护甲板/购买站因果为现场 hypothesis，需关/开无限弹药 A/B。

## 12. 2026-12-17 追加：崩溃导出读回 LDIR（v6.6.1）

崩溃日志由 `LDIR` (/data/user/0/…) 写成，导出器却从 `dir` (/sdcard) 读 lab310 tail / crash-last，
所以 6.6.0 的 5 份导出 tail 都空、`crash/last.json` 都 `(none)`（crash-6.6.0 报告 §6）。三条受控补丁：
`crash-export-tail-ldir` 改读 `LDIR+'lab310.jsonl'`；`crash-export-last-ldir` 改读 `LDIR+'crash/last.json'`；
`crash-export-frames24` 让 `labCrashSurface` 保留 24 帧（此前写前截 8 帧，后段栈丢失）。

## 13. 2026-12-17 追加：固定人机的 settings 白名单（v6.6.1）

固定人机开关存在 settings JSON 的 `combat.freezeBots`。基线 `normalize()` 会用 `COMBAT_DEF` 白名单逐项
`pick`，缺 def 时新字段会被静默丢掉；因此另加两条受控补丁 `combat-freeze-bots-def`（`freezeBots:[0,1]`）和
`combat-freeze-bots-default`（`freezeBots:0`）。boot_core 的默认值 0 不写进 JSON，以保持 `settings-save:`
默认快照逐字节不变；只有 1 才写出。`lab_page.lua` → `boot_page.lua` → `boot_core.lua` → baseline
`labCombatCfg.freezeBots` → `src/js/fixed_bots.js` 的链路由 `test_stability_fixes.py` 钉住。

## 14. 2026-12-17 追加：局域网过局后状态消失（v6.6.3）

两条受控 baseline 补丁，均来自 otherwzm 202612170057 的 `[lobbykeep]` 语义（静态）。

- `lan-party-host-state`：v6.6.3 原为 `hostWanted || lanCanRespond()`；2026-12-18 21:24 runtime
  更正为主机过局后 `hostWanted=true` 但 `partyActive=0/canRespond=0`，仍假报“正在应答”。
  现要求用到 `hostWanted` 时 `g_party 0x5da2db8 +0x51ec9(active)` 必须非 0（`|| lanCanRespond()`
  保留）；party 没了就不算 host。读失败仍退原判定；`+0x51ec8(host)` 的信号见 `lan-state-party-signals`。
- `lan-reset-vm-state`：`labLan` 返回 `resetVm()`，清 `lastSig/lastCmd/扫描状态/旧 servers/nextAt`，
  由 `src/js/lan_fix.js` 的 sidekeep tick 在 `labVmAt` 变化时调用。这样新 UI Lua VM 能得到
  `ProjectWZMLanState`，且新 `lab.lanCmdSeq` 从 1 重来的命令不会被旧 `lastCmd` 吃掉。
  不清 `hosting`（每次由 party 位重算）、不把 host 写盘、不重置任何 native hook。

## 15. 2026-12-18 追加：房间页回读 party/canRespond 信号（v6.8-dev）

`lan-state-party-signals`：`pushState` 原来只有 `hosting`（已被 host-state 补丁改读 hostWanted，
分不清“真还有 LAN 应答”与 party active/host），也没有 canRespond 可回读。只读
`g_party 0x5da2db8 +0x51ec9(active)/+0x51ec8(host)` 与 `lanCanRespond()` 写
`st.partyActive/st.partyHost/st.canRespond`，并加入 lastSig。纯读，不改 host 判定。
before 4e7e9b3a… → after b4f724b1…；ABI 无新增偏移（均已在 0x5da2db8 / 0x3568ac0 条目中）。
证据等级：读取地址取自既有 static lanCanRespond 链与 party 0x51ec8/0x51ec9 字段；设备仍待验。

## 16. 2026-12-18 追加：配装存储回退 otherwzm records，删除 v2 树补丁

- 删掉 `equip-setpath-parent-value`（它与整段 v2 `setPath` 随树格式一起退役）及 `labeqfix` 启动恢复块；新增 `equipment-store-otherwzm-records`（`unpacked/harness/baseline.js:1212-1355`，前 4e556ecd… → 后 83e68018…，6,421 → 5,108 字符）。
- after 是 otherwzm defaultLua:320-408 对应的 records 模型：`wzm-1797-equipment-v1` 的有序数组、typed path、立即写 .tmp→.bak→file；额外包含旧 v2 树一次性迁移（walk `groups`，保留 `$v` 和数字键）与 `equipment-migrated` 日志。没有搬旧 JS 的 3 秒节流。
- `equipment_fix.js` / `labeqfix` 删除再无需恢复块：v1 reader 自己 try/catch 读 `.bak`。
- 回归：`tests/python/test_equipment_records.py`（8）、`tests/js/equipment_store_test.js`（18 断言）、`tests/python/test_harness_patches.py` 重写；旧 `test_equipment_tree.py`、`test_equipment_fix.py` 删；泵行为快照原样通过。

