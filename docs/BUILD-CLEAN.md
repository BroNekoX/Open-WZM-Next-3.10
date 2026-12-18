# 干净基线构建（clean_base）· 拼装与离线校验

范围：`tools/clean_base.py` 这条「基线 split 原样 + 受控拼装」的路，也就是**唯一出包路径**。
`archive/build-line/`（模板线）是另一条历史线的快照，产物与安装包无关，不要混用。

## 1. 一句话

基线 harness（`abi/baseline.json` 的 apks → `arm.apk` → `liblab.startup.so`，实为 JS 文本）
**只经一个纯函数** `assemble_harness(base_js, body, page, gfx_extra, with_js, probe, oldmap, brd)`
做受控追加；`check` 与 `lua` 共用它，所以「检查的那份」与「出包的那份」不可能分叉。

## 2. 管线

```
abi/baseline.json ──> dist/release/v5.0.0-Beta8/*.apks ──> arm.apk ──> liblab.startup.so (JS)
                                                                   │  (BASE_HARNESS_SHA256 校验)
src/lua/lab_boot.lua (或 LAB_BODY) ────────────────────────────────┤
page_source() = lab_page.lua + part_*.lua                          ├─> assemble_harness() ─> harness
  (或 LAB_PAGE)                                                    │                         │
page 分段里的 key='...' ──> gfx_extra() ───────────────────────────┘                         │
src/js/*.js ──> splice_js()（/* GENERATED:<name> */ 块）─────────────────────────────────────┤
                                                                                            v
                                                    check_assembled()（node/Lua/还原/幂等/labfix/gate）
                                                                                            │
                                                            PASS ─> unpacked/splits/arm.apk（重签）
                                                                 └─> unpacked/harness/current.js
                                                                 └─> unpacked/splits/.harness.json
                                                                                            │
                                              tools/pack.py zip_splits ──────────────────> dist/**.apks
```

## 3. 纯函数与不变量

- `assemble_harness` 不读环境变量、不写文件、不碰网络/设备；`js_flags()` 把
  `LAB_NOJS / LAB_PROBE / LAB_NOOLDMAP / LAB_NOBRD` 翻译成参数，由 `cmd_check/cmd_lua` 传入。
- 受控区域只有四处：`const defaultLua` 字面量、`const LAB_PAGE_LUA` 字面量、
  GFX 白名单追加、`/* GENERATED:<name>:begin|end */` 块。其余字节必须与基线逐字节一致
  （`mask_controlled` + `check` 的「受控区域还原」项）。
- 页面**只经** `const LAB_PAGE_LUA` 进 VM：基线 prelude 里有
  `pre+='rawset(_G,"ProjectWZMPageSource",'+JSON.stringify(devPage||LAB_PAGE_LUA)+');'`，
  所以不需要也不允许再把页面 `rawset` 进引导体。历史上那行前缀导致：
  页面被嵌两遍（合并线 harness 652,899 B → 488,844 B）、且只推 `dev_page.lua` 时
  内联前缀会把热更页面盖回去。Beta8 配置同样从 387,380 B 降到 342,528 B。
- `labfix` 块内容钉死 `LABFIX_SHA256`（551 B，含两端标记）；守卫字
  `0x97fff9ee → 0xd503201f`（`libgame+0x3b54ef0`）必须在。改它要同步改常量 + 本文档。
- 泵闸门**不是新增项**：基线自带 `labPumpGate` / `Interceptor.replaceFast(b.add(0x47ded18))` /
  `LAB_CTL`。check 断言这三者在产出里的出现次数与基线**完全相等**，且插入块里不出现。
- 页面/引导体各只嵌一次：`check` 用 `json.dumps(...)` 计数证明。
- 当前产出的大小/sha256/字数不写死：`python tools/check.py` 会打印并向
  `work/tmp/clean_check/manifest.json` 写入唯一真值；旧值只在 CHANGELOG 的历史段落里。

## 4. check 做什么（`python tools/clean_base.py check`）

只写 `work/tmp/clean_check/`（`harness.js`、`manifest.json`）以及基线缓存
`unpacked/harness/baseline.js`，**不写** `unpacked/splits/`，**不覆盖**
`unpacked/harness/current.js`（那是 `lua` 的产物）。

| 检查 | 判据 |
|---|---|
| 基线身份 | 基线 harness sha256/字节 == `BASE_HARNESS_SHA256` / `BASE_HARNESS_BYTES` |
| JS 语法 | `node --check` 产出的 harness（没有 node = FAIL，不跳过） |
| Lua 语法 | `lupa` 编译引导体与页面（没有 lupa = FAIL） |
| 受控区域还原 | 把受控区域替换成占位符后，产出 == 基线 |
| 幂等 | 对产出再 `assemble` 一次：字节相同、`made` 全 False |
| 页面/引导体单次嵌入 | JSON 字面量各出现 1 次；`defaultLua` 解码后 == body |
| 无页面前缀 | `defaultLua` 与 body 逐字节一致（页面没被前缀塞进引导体） |
| labfix 守卫 | 块 hash == `LABFIX_SHA256`，三个关键 token 在 |
| fps 守卫 | `labfps` 块里的函数/返回地址/目标槽/刷新率都还在 |
| pump gate 不变 | 三个闸门符号计数 == 基线，插入块里不含 |
| 标记块配对 | 每个 `begin/end` 各 1 次，块名 ⊆ 允许集合（随开关变化） |

## 5. lua 做什么（`python tools/clean_base.py lua`，或 `tools/pack.py`）

1. 从基线 apks 取 harness（缓存 + pin 校验）；
2. `assemble_harness` → `check_assembled`；
3. **只有全部 PASS** 才写 `unpacked/harness/current.js`、重签 `unpacked/splits/arm.apk`、
   写 `unpacked/splits/.harness.json` 并打印 manifest。
   FAIL 时直接退出，arm.apk 保持原样（旧版是先写产物再 `node --check`）。

manifest 字段：`baseline_apks / baseline_harness_sha256 / body_source / page_source /
body_sha256 / page_sha256 / harness_sha256 / harness_bytes / blocks / flags /
gfx_extra_chars / labfix_sha256 / created_at`。
`tools/pack.py` 会在容器组装完之后把产物里的 harness 读回来核对 `harness_sha256`。

## 6. 常用命令

```bash
python tools/check.py                                # 全部门禁（推荐）
python tools/clean_base.py check                     # 只做拼装校验，不动产物
LAB_REFRESH=1 python tools/clean_base.py check        # 强制重新从基线 apks 抠 harness
python tools/clean_base.py status                     # 看 unpacked/splits 现在是什么
python tools/clean_base.py extract && python tools/clean_base.py page   # 重摊 split + 换启动页
python tools/pack.py --splits-only                    # 校验 + 重签 arm.apk（装机用）
python tools/pack.py v6.0.0-Beta3 --release            # 校验 + 重签 + 组装对外包
python tests/python/test_clean_base.py                # 纯函数回归（离线，不读基线包）

# 恢复 Beta8 原样 Lua（设备当前验证过的那套）：
LAB_BODY=unpacked/baseline-5.0.0-Beta8/body.lua \
LAB_PAGE=unpacked/baseline-5.0.0-Beta8/page.lua python tools/clean_base.py lua
```

## 7. 换基线

1. 把新包放进 `dist/release/<ver>/`（对外）或 `dist/internal/`（内部）；
2. 改 `abi/baseline.json` 的 `apks`；
3. `python tools/clean_base.py extract`（重摊 5 个 split，会覆盖 `unpacked/splits/`）
   → `python tools/clean_base.py page`（把当前启动页换进去）；
4. `LAB_REFRESH=1 python tools/clean_base.py check`：它会因为 pin 不符而停下，
   把打印出来的新 sha256/字节数写进 `clean_base.py` 的 `BASE_HARNESS_SHA256` / `BASE_HARNESS_BYTES`；
5. 若 `labfix` 的指令字/地址要跟着改，必须按 AGENTS §5 标证据并更新 `LABFIX_SHA256`；
6. 再跑 `python tools/check.py`，PASS 之后才谈出包。

## 8. 不要做

- 不要往 `defaultLua` 里再塞页面（`rawset(_G,"ProjectWZMPageSource",...)` 前缀）——
  基线 prelude 已经消费 `LAB_PAGE_LUA`。
- 不要为「让它先能跑」在拼装里加 fallback/重试；check FAIL 就停下来修源。
- 不要把 `archive/build-line/lab_startup.template.js` 或 `archive/build/dNN/lab_startup.js`
  当成本工具的输入或输出。
- 不要手工改 `unpacked/splits/arm.apk` / `base.apk`；它们只由 `lua` / `page` 覆盖，
  `extract` 会把它们还原成基线原版。
- 不要让 `unpacked/splits/.base` 与 `abi/baseline.json` 指向不同的包（`check.py` 会因此 FAIL）。
