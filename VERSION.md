# WZM Next v7.1.0（71010） · 2027-01-01

| Nexter 更新通道 | 内嵌版本 | 增量合计 |
|---|---|---:|
| [Next](updates/nexter/version.json) | `71010(v7.1.0)` | 771,618 B |
| [Recomp](updates/nexter/foreign/version.json) | `71010(v7.1.0-recomp.202701010023-otherwzm)` | 2,466,153 B |

在 Nexter 首页检查更新。选择对应的通道，按系统提示确认安装。无需卸载。仓库不提供游戏 APK 或私有签名材料。见 [更新说明](docs/NEXTER-UPDATE.md) 与 [版本切换](docs/FOREIGN-MODE.md)。

## 历史记录

> 2026-12-17：对外升级到 **v6.7**（v6.6.3 开发线定版）—— 启动页真实状态显示、多人阵营、LAN 过局/踢人和其它修复见 [CHANGELOG](CHANGELOG.md)。
> **2026-12-18：v6.7 之后还有一条开发线（未出对外包）**：LAN 二轮修复、guest 自绘房间层（房主回选择页）、统一 LAN 角色、配装存储回退 otherwzm records、对局页 2×4 同款卡、251 单测；内部包 `dist/internal/v6.8-dev.apks` 已打；见 CHANGELOG 的 v6.8-dev 段与 [docs/LAN-NEXT.md](docs/LAN-NEXT.md)。v6.7 对外包未改。

## 1. 历史版本 v6.7

| 项 | 值 |
|---|---|
| 版本号 | **v6.7（对外，2026-12-17）** |
| 对外包 | [`dist/release/v6.7/WZM3.10-Next-v6.7.apks`](dist/release/v6.7/WZM3.10-Next-v6.7.apks) |
| 包大小 | 2,158,756,199 字节（2.01 GB） |
| 整包 sha256 | `4fcaca0f58539fffe364f10b49f511a5635f5d16856580c2ef7f6be665598569` |
| 当前装机产物 | `unpacked/splits/`（已覆盖安装到 OnePlus 9，`booted:true`） |
| harness | 1,455,638 字节 sha256 `549d1ba557205f54…`（`unpacked/harness/current.js`） |
| 页面/引导体 | 页面 Lua 158,794 字符；引导体 142,780 字符；`src/web/index.html` 76,357 字节 |
| 门禁 | `python tools/check.py` → **RESULT PASS**（258 项 Python 单测；ABI 117 项；`check_page.py` PASS） |
| 开发线门禁（2026-12-18，**已重装 21:59**） | harness 1,480,042 B / sha256 `d2bc0dde…`；`check.py` PASS（254 单测，ABI 128）；`pack.py --splits-only` + `dev.py install` 已上机；join-wait 全跳过仍待实房验证 |

v6.7 是 2026-12-17 v6.6.3 开发线的定版（细节见 [CHANGELOG](CHANGELOG.md)）：
- 启动页恢复每秒全量查询，显示 CDNIStateString 的真实阶段与进度，去掉 90s 静默；
- 多人阵营写入与持久化、1.5x 人机伤害、LAN 主机状态/过局/踢人修复；
- 其它见 CHANGELOG。

上一版对外目录：[`dist/release/v6.6/`](dist/release/v6.6/)（v6.6，2026-12-16）。更早的 Beta 记录保留在下文，作为历史。

## 1.1 更早的对外包记录（v6.0.0-Beta3）

| 项 | 值 |
|---|---|
| 版本号 | **v6.0.0-Beta3** |
| 对外包 | [`dist/release/v6.0.0-Beta3/WZM3.10-Next-v6.0.0-Beta3.apks`](dist/release/v6.0.0-Beta3/WZM3.10-Next-v6.0.0-Beta3.apks) |
| 包大小 | 2,158,052,071 字节（2.01 GB） |
| harness | `unpacked/harness/current.js`，754,401 字节 |
| harness sha256 | `a7486da6c38da6a6726318508702f7dcf1f9731e5d39421afb050323aab665d1` |
| 页面 | 176,057 字符 sha256 `3bd8e7c1…`；引导体 116,708 字符 sha256 `f8368574…` |
| 打包基线 | `dist/release/v5.0.0-Beta8/WZM3.10-Next-v5.0.0-Beta8.apks`（harness 336,106 B，`99c99deb…`） |
| 门禁 | `python tools/check.py` → **RESULT PASS** |
| 装机产物 | `unpacked/splits/`；重装用 `python tools/dev.py install` |

**v6.0.0-Beta3 相对 Beta2 改了什么**（细节见 CHANGELOG；逐条证据见 docs/）：

- **设置页扩到 8 个页签**（显示 / 图像 / 细节 / 高级 / 键鼠 / 键位 / 改名 / 关于），
  「界面」并进「显示」，新增自定义界面缩放 50%~150%（`ui_scale_pct`，持久化）；
- **局内 UI VM 重建**：`boot-ok:in-match` 不再清 `labInMatch`，局内用最小泵切 HUD
  （日志 `hud:w=1;id=MPHUD`，MW22 HUD 生效），回大厅才重新走完整引导；
- **战区撤离点**：`noapache` dvar 注册为 0，失败只记一次、不 fatal；
- **键鼠停用（parked）**：上游 `[kbm]` 实测在手机上不驱动角色（引擎的控制器 poll 一帧没跑，
  见 `docs/KBM-PORT.md` §9）；设置页两页与框架全部保留，默认不 attach，
  `globalThis.labKbmForce=true` 可恢复原路径，等上游更新；
- **导演事件日志不再逐帧写 /sdcard**：封顶事件只计数、30 s 汇总一行（主线程同步 FUSE 写）；
- **新增帧时间尺子** `tools/perf.py`（SurfaceFlinger present 时序 → p50/p95/jank/fps），
  口径由 12 条单测钉死，供画质档位 A/B；
- 门禁：105 项 Python 单测全过；harness 658,757 → **754,401 B**（键鼠块 + 设置页）。

**已知问题**：无人机这一种连杀仍会原生中止（SIGABRT，栈在 libart / boot.oat，不是 Lua 错误），
其余连杀正常；键鼠等上游新实现。

**v6.0.0-Beta2 相对 Beta1 改了什么**（上一版，保留）：

- 选择「战区」时不再另开一页，内容并进「基本」页；战区专用的两张表（HUD/规则）跟着走；
- 设置新增「高级」子页（导出日志 / 陀螺仪采样率 / 陀螺仪平滑 / 线程优化），都是真写入而不是假按钮；
- 「图像」页恢复渲染倍率 50%→100%，并真的改引擎的渲染档；
- 「改名」页与启动页的重命名打通（启动页 `labName:` 已发出，消费侧待做，见 reverse/findings）；
- 启动页去掉「跳过」按钮，改成 beta8 那样的自动推进；卡在原生「正在连接更新服务器」的根因
  （提前放行 prelogin fence）已修；
- 经典地图装好之后重进游戏不再回退成「未安装」（mapPacks 单调并集 + 页面重建时刷新）；
- 顶栏「选项」按钮高度与「关于」对齐。

## 2. 所有的包都在哪

### 2.1 对外发布（`dist/release/`，**不要删**）

每个都是一个完整 `.apks`（base + arm + asset + en + xx 五个 split），覆盖安装、保留数据。
文件名里的版本号是发布版本号；个别包沿用旧目录名（见备注）。

| 路径 | 大小 | 是什么 |
|---|---|---|
| `dist/release/v6.7/` | 2.01 GB | **当前最新**，harness 1,455,638 B |
| `dist/release/v6.6/` | 2.01 GB | 上一版，harness 1,425,761 B |
| `dist/release/v6.0.0-Beta5/` | 2.01 GB | 实际为 Beta7 构建改名为 Beta5，harness 1,367,961 B |
| `dist/release/v6.0.0-Beta4/` | 2.01 GB | Beta4 对外包 |
| `dist/release/v6.0.0-Beta3/` | 2.01 GB | Beta3，harness 754,401 B |
| `dist/release/v6.0.0-Beta2/` | 2.01 GB | Beta2，harness 658,757 B |
| `dist/release/v5.0.0-Beta8/` | 2.01 GB | 上一个稳定对外版，**也是打包基线**，harness 336,106 B |
| `dist/release/5.0-Beta4/` | 2.01 GB | 更早的 5.0 对外版 |
| `dist/release/5.0-Beta2/` | 2.01 GB | 5.0 线早期稳定版 |
| `dist/release/v4.5/` `v4.4/` `v4.2/` `v4.1/` | 各 2.01 GB | 4.x 线对外版（v4.1 文件名是 `v4.1b`） |
| `dist/release/v3.5/` `v3.3/` `v3.1/` | 各 2.03 GB | 3.x 线对外版 |

### 2.2 内部迭代（`dist/internal/`，只自己装）

| 路径 | 是什么 |
|---|---|
| `dist/internal/WZM3.10-Next-v6.0.0-Beta1.apks` | v6 第一版，已被 Beta2 取代（用户反馈闪退） |
| `dist/internal/WZM3.10-Next-v5.0.0-Beta7.apks` | Beta8 之前的迭代 |

### 2.3 开发产物（`work/` 与 `unpacked/`，可重建）

| 路径 | 是什么 | 删了会怎样 |
|---|---|---|
| `unpacked/splits/` | 5 个 split 的缓存，也是装机源；`arm.apk` 是构建输出 | 重新 `python tools/clean_base.py extract` + `page`；`--splits-only` 会重建 arm |
| `unpacked/harness/baseline.js` | 基线 harness 解包缓存（带 sha pin 校验） | 下次 `check` 自动重抠 |
| `unpacked/harness/current.js` | 本次拼装出的 harness（出包输入） | `python tools/clean_base.py lua` |
| `unpacked/baseline-5.0.0-Beta8/` | Beta8 原版的 harness / 启动页 / 两份 Lua / base.apk，用于回滚对照 | 可从基线包重抠 |
| `work/tmp/` | adb 临时目录、`check` 的 dry-run 输出 | 随时可删 |
| `dist/keys/` | 签名用 keystore | **不能删**（删了签名就换，玩家要卸载重装） |

### 2.4 其它位置

- `abi/baseline.json`：**打包基线指针**，改基线只改这个文件（并同步 `clean_base.py` 里的 harness pin）。
- `abi/3.10-cn.json`：库哈希 / 偏移 / 原型，校验器核对。
- `ref/libs/libgame.so`：逆向用的库本体；`ref/openwzm/` 是函数边界与字符串交叉引用表。
- `reverse/`：逆向结论（`findings/`）、表与导出（`data/`）、崩溃报告（`crashes/`）。
- `archive/`：历史只读（旧文档、旧版本素材、旧工作台、模板线）。

## 3. 怎么打包

只改 `src/`（以及确实需要时的 `tools/`），产物一律由脚本生成。**先过门禁再出包**。

```bash
# 1) 门禁：必须 RESULT PASS
python tools/check.py

# 2) 出对外包（约 1 分钟：重签 arm 5 s + 组装容器 16 s + 产物自检）
python tools/pack.py v6.7 --release
#    -> dist/release/v6.7/WZM3.10-Next-v6.7.apks
#    -> 同名 .manifest.json（harness sha256 / 组成 / 基线）

# 3) 只想装机测：不写 2.1 GB 容器
python tools/pack.py --splits-only      # 只重建 unpacked/splits/arm.apk（约 5 秒）
python tools/dev.py install             # 覆盖安装（约 1-3 分钟，保留数据，装前自动停游戏）
```

`tools/pack.py` 自带两道保险：开工前核对 `unpacked/splits/.base` 与 `abi/baseline.json` 一致
（防止混进别的底包），收工后把产物里的 harness 读回来比对 sha256（防止装了个空壳）。

### 打包规则

1. **基线只认 `abi/baseline.json`**。以前按 `dist/` 排序取「最新」会选到 v4.5，
   装上去等于把整个 app 静默换回旧版 —— 现在换基线必须手改这个文件。
2. **产物里只有 `lib/arm64-v8a/liblab.startup.so` 会变**，其余 split 逐字节搬运；
   `base.apk` 只在换过启动页时变，所以能覆盖安装、保留玩家数据。
3. **对齐与签名**：`repack_harness.py` 直接按页对齐写 zip（`.so` 4096、其它 4），
   省掉 zipalign 再过一遍 345 MB；`arm.apk` / `base.apk` 会重签（`dist/keys/wzm.keystore`）。
4. **出包前清热更文件**：`python tools/dev.py clean`。媒体目录里留着
   `dev_body.lua` / `dev_page.lua` 时，harness 会读文件而**不执行内联源码**，
   测的就不是你要发的那个包。
5. 发布版本号体现在 `dist/release/<ver>/` 目录和文件名；harness 的 `LAB_VER` 是基线身份
   `d199`，装机后 `state.json` 的 `ver` 也是基线身份，不是发布版本号。
6. 产物写出来就核对：`python tools/inventory.py --dist` 刷新 `dist/MANIFEST.md`。

## 4. 出包后怎么确认

```bash
cat dist/release/<ver>/*.manifest.json     # harness sha256 / blocks / 基线
python tools/inventory.py --dist           # 刷新清单（体积、时间、harness sha）
adb shell cat /sdcard/Android/media/com.activision.callofduty.wzm310x/state.json
                                           # ver / booted / bytes / dev；dev:true 说明在走热更
```

## 5. 已知状态

- 踩坑清单：`docs/PITFALLS.md`
- 拼装原理与 check 项：`docs/BUILD-CLEAN.md`
- 目录职责与路径契约：`docs/STRUCTURE.md`
- 逆向结论与证据等级：`reverse/README.md`
