# CHANGELOG

## v7.1.0（71010） · 2027-01-01

- 同步 Next 与 Recomp 202701010023 的签名更新。已验证从 70003 重建两种版本以及同编号双向切换。
- 改进鼠标相对位移、焦点切换与武器检视键位；调整 LAN 加入和对局 UI，修复战区难度保存。
- 佛丹斯科可选 32、48、64、96 人。首次启用高人数时先保存并完全重启游戏；高人数整局稳定性仍需真机测试。


## v6.8-dev（2026-12-18，内部包）· LAN 第二轮：连接 / 重载大厅 / guest 配装 / 过局等 host

> v6.7 之后的开发线，内部包 `dist/internal/v6.8-dev.apks`。最新 harness 1,478,249 B，sha256
> `11dabfb07d0ca381…`；`python tools/check.py` PASS（251 项 Python 单测，ABI 127，18 个 bss），
> `python tools/check_page.py` PASS。
> 已在 OnePlus 9（6058fbe3）覆盖安装并实机联机：**加入别人的房间成功并进入了对局**。
> 该实机联机是上一轮构建；2026-12-18 19:07 装的 1,478,641 B 构建含已回退的命中音效误改（§12），
> 回退后 1,477,692 B 构建已重新覆盖安装（§15）；之后音效块被证明与 v6.7 逐字节相同，
> 真正的问题是 AAudio worker 写失败后退出，20:02 的 `ensureLive` 修复并重装（§17）。
> 只新增内部包，没改 v6.7 对外包和 VERSION 的对外版本号。
> **21:59 已重装源码线**：check PASS（254 单测，ABI 128），harness 1,480,042 B / sha256 `d2bc0dde48068ec4…`；`pack.py --splits-only` + `dev.py install` 已上机。join-wait 改为全跳过，但实测同房间仍“无法连接”，根因未定（§19）。

### 1) “无法连接到主机”：加入别厅前先离开当前 party（runtime 打通）

- 现场：先开过 host → STOP HOSTING → 扫到别人 v6.7 的房间 → 点加入 → 系统弹“无法连接到主机”；
  `lan-op join idx:0 ok:true` 后 party 仍 n=1、team 0。
- 机制（static）：停止主机后 1 s 的 `labTick` 又 `xstartprivateparty`（为清旧成员表）；baseline 的
  `lanJoin(0,sessBuf)` 不检查当前 party，还在旧 party 里直接加入会被拒。otherwzm js:1133-1146 的 join
  分支会先 `inParty(party,me)&1`，不同厅再 `mk(tmp,v,0x1e); leave(party,tmp)`，然后才 join。
- 修法：`lan_fix.js` 在 `0x14c76f8(lanJoin)` 的 Interceptor onEnter 里，用
  `0x5658320→party* / 0x1196d68(me) / 0x1244370(inParty) / 0x12443c0(sameParty) / 0x2893508(mk) /
  0x12445cc(leave) / 0x567b5c8(reason)` 按老外顺序做清理；同一个厅只记 stat，不动。
- ABI 新增 7 条：`lan_party_inparty`, `lan_party_sameparty`, `lan_party_leave`, `lan_me`,
  `lan_leave_reason_make`, `lan_current_party_ptr`, `lan_leave_reason_value`。
- 验收（runtime）：新 build 后再点加入同一位 v6.7 host 的房，成功进局。装前所有证据见本轮对话日志。

### 2) 加入后“一直重载大厅”：lanGuards（static 移植；需再生一双机现场确认）

- 老外注释（gfx:3095-3118）：join 会让主菜单重新挂 `FenceGroups.MainMenuMobile`，登录 fence 永不通过；
  且 `FlowManager.isPartyUIRootDirty` 卡住，自动导航失败，整个菜单每帧重建（闪、~8fps -> “重载大厅”）。
- 修法 `boot_gate.lua` 的 `Lab.lanGuardTick(top)`（主菜单是栈顶才跑；`boot_pump.lua` 每拍 `Lab.top()` 后调用）：
  - 清 `FenceGroups.MainMenuMobile` 并加 `__newindex` 元表拦截它被重新写回；
  - `fm.isPartyUIRootDirty and not fm.isGameModeUIRootDirty`、`frontEnd.lobby.partyUIRoot==PartyUIRoot.MAIN_MENU`
    且 MainMenuMobile 在 menuInfoStack 时，连续 3 拍仍 dirty 就置 false（一次，日志 `lan-guard`）。
- 状态只在本 UI VM（chunk local）。帮助函数放 boot_gate 是为把 boot_pump 控制在 540 行预算内。
- 状态：已安装；本机尚未看到 `lan-guard` 日志（只有真有 dirty 才记录），所以**还不能说这条已实测根治**。
  下一步先让 guest 重加入、host 不要秒启动：看 `boot-ready`/pump 是否每秒重复，并等 `lan-guard` 日志。

### 3) 有人一直“卡在选择配装”：gueststats 覆写 stats source（runtime 只看到开关触发）

- otherwzm gfx:2641-2659 / js:1172-1181：join 把 role 切到 online，online 档案在离线没载入过 -> 无玩家数据，
  玩家进配装/操作员界面会卡或空。修法是 per-controller stats-source override，
  `0xbacf760 + c*16 + 0x180` byte flag = 1，`+0x184` int = 1（c=0）。
- 我们的条件：party active 或 `labLanHostWanted`，且 `labInMatch!==1`；退出后延迟 30 s 才允许恢复
  （防 BR 重建 lobby 时短时读到 solo）。500ms tick；查 `wzm-lobby stats source: offline profile kept (guest/host)`
  已在 809236 的 t=76375 出现（runtime：开关生效）。实际 “选择配装”界面已恢复没有人工确认。
- ABI 新增 `guest_stats_override` (0xbacf760, data)。

### 4) “结束一局房间都没了”：guest 不点离开，等 host 收局（已写，未实测）

- otherwzm gfx:6069-6126：guest 在 matchOver 后点“返回大厅”的 leave 是 stop=true（0x20e5788 类）——会退出
  双方 party；host 的 stop=false leave 则保持 lobby。因此 guest 不能先走。
- `boot_gate.lua` 加 `Lab.lobbyKeepTick`（in-match 的最小泵也会每拍 pcall 它；boot_pump 的
  `labHookTick` 也调用）：
  - 在 Engine 表按 `tostring(key):find('f0a98e9884853762')` 找 leave 并包一层（原函数保留为 lkOrig）；
  - `stop==true and CONDITIONS.InGame() and DataSources.inGame.MP.match.matchOver:GetValue(0)==true`
    且 “真人>1 + 不是 host”（与 boot_match 的 guest 定义一致）时直接 return，记 `lkWaitAt`；
  - 20 s 后仍在对局里：调用 lkOrig(true,'StopServerAndLeave') 兜底（lkDone，防重入）。
- 日志：`lan-leave`：`guest waits for host after match` / `leave wrapper installed` /
  `host did not end match in 20s`。**本轮未看到这些日志（用户进对局后没有回传结束阶段）**。

### 5) 常驻检测（不再用一次性探针）

- JS `lan-probe`（lan_fix.js）500ms 比较：`vm/inm/hw/st/sv/skw/sets/fs/kicks/ref/err`，只在变化时
  `log('lan-probe',…)`；之前临时装在 `globalThis.__wzmLanProbe` 的秒表不再需要。
- Lua `lan-party`（lab_page.lua，lanTabSig 变化时）：`n=… host flag br | name:team:idx:h:me`，用于抓
  成员/队伍变化。`boot_page.lua` 把 boot chunk 的 `Lab.log` 挂到 `lab.__lanLog` 给页面用。
- `lan-start`：guest 拦下点“开始游戏”（guest-block|n=）和 host 真开 LAN 房的 n/mode。
- 以上都是只读检测（另外还有 7 个 join 清理和 1 个 gueststats 的 ABI 条目）。

### 6) 测试与其它

- `tests/python/test_lan_fix.py` 新增 3 组（5 个）：join 清理接口/ABI 顺序、lanGuard+gueststats、guest 等 host 20s。
  总测试 258→263；ABI 117→125，bss 17→18。
- 入本轮前工作树里还有一条别的临时诊断 `android10-exception-probe`（12 条 baseline 补丁）；它的行数测试
  之前因为没同步而 FAIL，本轮只把 `test_harness_patches` 的期望从 11 改成 12（没改该补丁逻辑）。

### 7) 仍未解决 / 下一轮第一件事

- **队伍**：开局前实测 host team=2、3 个真人 guest 全 team=0（n=4）；进入对局后他们仍 team=0。
  `sideKeep` 只写 slot 0（老外也如此，其 Android 侧 `party_requestTeam` 到不了 console）。
  下一轮由 host 在开赛前按 slot 给所有真人 xuid 调 `0x1246bf0(party,slot,want)`（用 0x119561c 或
  slot*0x240+0x22f8 读取；别用 memberIndex 当 native slot）。验收看 DataSource 每人的 team/开局 spawn。
- host 设置广播（老外 lobby_set/lobby_poll）未搬：guest “房间信息”看到的是自己旧设置，不是 host 的地图/
  模式/人机/规则；该做。guest 主动 `lobby_leave`、断连 dialog、max players 自动踢、lobby_mem、
  BR LAN 都未做。细节与建议顺序见 docs/LAN-NEXT.md。
- 日志落盘有坑：`WZM-logs.txt` 只有旧 session 653877（22:55），后两个 session 的 `lab.py log` 是在内存
  ring 里读的；重启后拿不到。下一轮要在测试结束前后导出并保存关键段。

### 8) 自绘 LAN 房间：从主机/加入进入，可点配装/退出/开始（12-18 下午实机）

- 新 `src/lua/part_lanroom.lua`（加入 PAGE_PARTS）`M.buildRoom(parent)`：整屏自绘层，左房间信息
  （身份/房主/地图/玩法/人机/本机地址/状态），右 12 行成员（名字/队伍/房主·你），
  底部「配装」「退出房间」「开始游戏」（仅 host）/等待文案（guest、「正在加入…」）。
  roster 只读 alwaysLoaded.activeParty.members（xuid>2^32 真人）；不写 party、不改 selection。
- `Lab.lanRoomTick`（boot_gate；boot_match.labTick 每拍调用）：MainMenuMobile top 时按 host 或
  n>1 或 `lab.lanRoomJoinAt`（join/joinip 发出后 30s pending）挂 overlay；``ProjectWZMMatchStart.phase~='idle'``
  或 `lanRoomDismissed` 后按条件摘除；同一角色/人数需稳定 1s 才开，防闪。
- 流程（runtime，adb 真点 + 截图验证过）：开始画面点「开始游戏」→ 选择模式 →「局域网」→「开启主机」
  → `closePage()` 回 MainMenu → 房间层出现（叠在 MainMenu 上）。「配装」→ 原生 MobileCustomizationHub
  → 返回仍是同一房间层（不重建）。「退出房间」→ ProjectWZMLanStop → hosting=false、overlay 摘除 →
  MainMenu。「开始游戏」→ phase=startPending、overlay 摘下 → 预载配装位 → 进入在局。
  join/joinip 发命令后也立刻 closePage，由 `lanRoomJoinAt` 窗口在 MainMenu 上显示「正在加入…」。
- 引擎约束（runtime）：`RequestAddMenu('labroompage')` 在 timer/processEvent 里调用时栈顶会变
  但屏幕仍显示旧 MainMenu（因此整条 page-stack 方案删了两处入口）；可点 UI 必须走 MainMenu。
  另在 labmodeselect build 末尾预建隐藏 room 层能收到 button_action（已验证），作为后备保留。
  **重要教训**：之前评估「overlay 点不动」是把 1080p 中心锚点坐标算错（y 495 与 945），实机按对的
  点后所有按钮都正常；不要再回退到“垫一层 UIElement 不接收触摸”的错误结论。
- `lab_page` 的 `closeSelectionPage` 导出等未用入口未保留；`lanRoomTick` 接受 labmodeselect
  仅为预建后备路径，正常 host/join 已在事件回调里 `closePage` 回 MainMenu。
- 本轮还保留：join 前取消 stop-host 的 `ProjectWZMLanRestartPartyAt` 定时器（防旧 timer 重建 party）、
  guest `lobby_leave` 通道与 2 条 ABI（118ee8c / 1246174）、VM 切换清 sideKeep want；
  state 补丁 `lan-state-party-signals` 已登记但 Lua 尚未消费。
- **未验收（下一轮）**：第二台设备 guest 加入后的页面、退出房间/配装；过一局后自动回房与 host 仍应答。
  本轮单机验证到进局为止（18:xx 实际进入港口地图，比分/时间在走），未等完整一局结束。

### 9) 收尾：房主不再进 guest 自绘房间层；LAN 角色判定统一（12-18 傍晚）

- 用户反馈：房主点「开启主机」后也被自绘房间层盖住，没法定图/选模式；只有 guest 才该进。
  根因是 gate 的 eligible 还把 host 自己算进去（`host or n>1 or pending`）。现在只有
  `roleName=='guest'` 或 `roleName=='solo' and pending` 才开层；`ProjectWZMLanHost` 成功与 host
  按钮成功都会清 `lab.lanRoomJoinAt`。房主回 MainMenu，用「选择模式」正常选图/玩法。
- 房主路径已真机点验（adb 真点 + 截图/状态）：开启主机 → MainMenu children=8、`__labRoomUI=nil`、
  hosting=true；再进选择模式拿到的 25 子元素页无 overlay；改图 工地→油厂、改玩法 团队死斗→占领
  的值都变（读回 `lab.selectedMap/lab.mpMode`），再改回；完成回主菜单 still hosting=true、
  `ProjectWZMMatchStart.button` 已绑定的原生开始按钮。**统一角色 helper 后未继续做设备回归**
  （用户说测试由他来做）。
- 统一角色（otherwzm `gfx.txt:2303-2315` lobbyRole 的规则）：新增 chunk-local `lanRoomRole()`，
  `rawset(_G,'ProjectWZMLanRole',lanRoomRole)`，返回 `'host'|'guest'|'solo', n`。规则：n>1 时
  `activeParty` 的 memberIndex=0 那行 `isMyPlayer` 为 true → host，false → guest；只有读不到并保持
  未知（nil）才回退旧的 hosting/AreWePrivatePartyHost 标志。`lanRoomTick`、`part_lanroom.refresh`、
  `boot_match.start` 的 guest 拦截、create 的 lanHost、`lobbykeep` 的 lkGuest、boot_pump 的 sidekeep
  现在都只问这一个 role；修掉了“gate 判 guest 但自绘页 refresh 仍被 st.hosting 判成 host、显示开始键”
  的分叉。`isMyPlayer` 读失败不再被压成 false（未知就回退），n=1 的 pending “正在加入…”仍可显示。
- guest 主动「退出房间」只发 `lobby_leave` 还少了老外 `lobbyFixPriv`（gfx:2384-2391,2485-2490）
  的一步：1 秒后把本机 private party 起回来（`ProjectWZMLanRestartPartyAt=os.time()+1`，走已有 labTick）。
  否则离开别人的 lobby 后主菜单会挂旧成员表。
- 这轮对照现有 otherwzm 参考（`unpacked/reference/foreign-202612170057`，未下载新包）还确认：
  它的 host 判定同样用 `me==host`（memberIndex 0）而不是 party host 位；guest LEAVE 后一样要 lobby_leave +
  lobbyFixPriv。未搬的仍是 host settings 广播/断线 dialog/lobby_mem/host settings 等功能，不算已在真机验收。

### 10) 配装存储：放弃 v3 树，回退 otherwzm records（12-18 晚）

- 用户决定直接搬 otherwzm 的配装存储。`src/lua/boot_equip.lua` 的 `equip-store` 块换成
  `defaultLua:320-408` 的 records 逻辑：成功 set 后把 `(group,mode,path,value)` 追加进
  `store.pending`；每个新 UI VM 都按 records 顺序 `node:set(value)`，再立刻
  `node:get()~=value` 严格验值。删掉 Next 的 `saveSet` 树、`writeLeaf/applyTree`、
  `store.continue` 预算、`ProjectWZMReapplyEquipment` / `ProjectWZMEquipFlush` /
  `__labEquipReapplyAt` 与 `ProjectWZMEquipApplied` 跳过；每次新 VM 都完整恢复。
- JS 的 `wzm-310-equipment-v2` 树（`baseline.js:1212-1355`）整段换成
  `wzm-1797-equipment-v1` records `Map`（旧 otherwzm / RC52 同模型）：path 数组保留
  number/string；修改时 delete+set 把最新值放末尾；立即写 `.tmp→.bak→主文件`。没有搬
  v1 JS 的 3 秒节流（它会丢 3 秒内的改动；RC52 C 的 `eq_save` 也是变更即写）。
  - 旧 v2 文件一次性迁移：遍历 `groups`→mode→叶子（含 `$v`、数字键）生成 records 并
    立刻写 v1（`equipment-migrated`）；`.bak` 回退仍保留。
  - 受控基线补丁 `equipment-store-otherwzm-records` 取代 `equip-setpath-parent-value`
    （后者随 v2 树删除）；总补丁数仍 13。删除 `labeqfix` 启动恢复块——v1 reader 自带
    try/catch 读 `.bak`，无需它。
  - `boot_pump` 仍用 `store.stats()` 的 restored/failed/mismatch 输出首条 persistence-probe
    （线上字符串未变），drain 协议未变。
- 测试：新增 `tests/python/test_equipment_records.py`（8 条，含新 VM 仍恢复、严格类型、
  failed、NonGame 白名单、移除 reapply）与 `tests/js/equipment_store_test.js`（18 断言，
  含 v2→v1 migration）；删 `test_equipment_tree.py` / `test_equipment_fix.py` 及对应 JS
  测试；`pump_behaviour_test` 快照原样通过。
- 门禁：`python tools/check.py` PASS，249 项 Python 单测，ABI 127 / bss 18；harness
  1,478,453 B sha256 `a2dafb9c…`；`check_page.py` PASS。未上设备，未出 dist，v6.7 包未动。

### 11) 对局子页：8 项统一 2×4 同款卡；删小字；视角从高级迁入

- 用户反馈：对局子页前 6 项是 2×3 的卡片，最后的「固定人机」却是一条 88px 矮横条，和前面的
  布局不齐；加上视角后应有 8 项，且各项下面的小字（如「对敌伤害倍率」）可以删掉腾位置。
- `src/lua/lab_page.lua`：`COMBAT_ROWS` 删掉全部 `sub` 小字；在它后面生成 `MATCH_ROWS` =
  6 项战斗增益 + 固定人机 + 视角。8 张卡走同一个渲染循环：2 列×4 行，每张 880×196、行距 210，
  从 -410 排到 +416（主卡片底 430）。每张都是「标题 + 同高同宽分段按钮」，最后两项不再是矮条。
- 固定人机沿用 `fixed_0/fixed_1`；视角新按钮 `view_1/view_2` 写入 `st.third`（初始化强制 boolean）。
  原高级页末尾的「视角」行（`av_1/av_2`）删除。右上角视角快捷按钮保留，它的高亮同步从只在「基本」
  移到所有子页（否则在对局页用新卡切换后右上角会显示旧状态）。
- 测试：新增 `tests/python/test_match_options_ui.py`（2 条）用 Lupa + LUI 桩真跑 `M.build(0)`，
  断言 8 张卡等宽等高、2×4 坐标、已无旧小字、点击 `view_1/2` 与 `fixed_0/1` 会改 `lab`；门禁从
  249→251 条。未上设备，视觉/点按请人验收：本地对局 → 对局。

### 12) 已回退：错把 `clientNum==0` 改成 `cg` 编号比较，命中音效全没

- 据 LAN 报告“guest 打中人没声、房主打中人时所有开了音效的端都响”，我把 `snd_replace.js` 的
  `ent+0x168 → ps+0x2c0 == 0` 本地命中，以及击杀的 `x1==0`，换成了
  `cg(0xe9b48d8)+0x107a70+0x2c0` 的编号比较（还写了 localClientNum/isLocalAttacker helper）。
- 用户 19:12 真机反馈：改动装上去后命中音效全没了。运行时探针看到改后 damage 里有 `0|0`
  的本机/攻击者编号对，但 CModule `snd_hit` 没被调用；同场 `cg+0x107a70+0x2c0` 还读到过 0/4/7。
  这个 cg 字段不是实体 ps 的同义本机 clientNum，不能拿它替换原判据。
- 回退：`snd_replace.js` 已恢复为 2026-12-15 验证过的 `ps+0x2c0==0` 命中、`x1==0` 击杀，删掉两个
  错的测试文件，ABI notes、`docs/PITFALLS.md` §24、`snd-deep.md` §10 全部改回原判据并留了回退记录。
  命中 12ms / 击杀 80ms 去重与原音屏蔽仍在；v6.8-dev 的 251 条测试 PASS。
- LAN 的「guest 无声、host 命中全端响」仍没有解释；在没有新的真机只读证据前不改原逻辑。

### 13) 清理；自绘 UI 用不用 WZM 内置组件（只读子代理调研）

- 清理 `work/tmp` 的 check 临时文件、pump 临时块、ADB 日志和 `__pycache__` 等可再生产物；
  `dist/`、`ref/`、`unpacked/` 缓存、逆向证据都没动。
- 本轮再清 `archive/workbench` 的旧实验脚本（31.7 MB → 只留 README 2 KB），按 `docs/STRUCTURE.md`
  §5 它本来就是可删的只读历史工作台。
- 自绘 UI 调研落 `docs/UI-COMPONENTS.md`：**没找到可 new 的 WZM 皮肤版 Tab / 开关 / 卡片 / 列表**。
  现在用的按钮其实就是内置 `LUI.UIButton`，只换了自绘底色和字；真原生 Tab/Switch 只能从已存在菜单树
  按 id 找，且与本包主菜单状态机耦合。参考 otherwzm 的 `_typeName` 扫描只能识别不能构造（hypothesis）。
  建议：先用现有 `LUI.*` 原语做 WZM 风格换皮；想换真原生控件必须先做只读 UI 树 dump。
- 这一轮没有重排全站 UI 配色/字号；用户确认路线后再动，避免无截图验证的视觉改动。

### 14) 19:07 覆盖安装本轮构建（OnePlus 9）

> 注：这次装的 1,478,641 B 构建含 §12 的命中音效误改；19:22 已回退并重装，见 §15。

- `python tools/dev.py install` → Success（5 splits in place，保留数据）；`dev.py restart --seconds 120` →
  44s `boot-ok:mp_mgl_hardhat;lobby=map-choice-ready:mp_mgl_hardhat`。`dev.py state`：`booted:true`、
  `dev:false`、`phase:pump`、`bytes:477391`、`ver:d199`。
- `lab.py status`：`armed:true`、`equipment:1182`。`lab.py code` → `labEquipmentStats` 为
  `wzm-1797-equipment-v1` / 1182 records / 145411 chars，`labSndRepState.ok:true`。
- Lua `ProjectWZMPageSource` 长度 204637：含 `view_1` / `MATCH_ROWS`，不含旧小字「对敌伤害倍率」——
  装到设备上的确是本轮页面；没点 UI、没做双机命中音效验收。
- 装完再次清 `work/tmp` 与 `__pycache__`，并停掉占用 adb.log 的本地 adb daemon；下次工具会自启。

### 15) 19:26 回退后的构建重新覆盖安装

- 回退到原命中判据的 harness：1,477,692 B，sha256 `885c17720bf928e3…`（251 单测 PASS，ABI 127）。
- `dev.py install` → Success；`dev.py restart --seconds 120` → 50s
  `boot-ok:mp_mgl_hardhat;lobby=map-choice-ready:mp_mgl_hardhat`。`dev.py state`：`booted:true`、
  `dev:false`、`phase:pump`、`bytes:477391`。
- `lab.py code`：`typeof labSndHitDiag === 'undefined'`（临时探针已无）、`labSndRepState.ok:true`、
  `labSndRep.enabled:true`。当前在菜单（`inm:0`），本题的原始命中判据已恢复。

### 16) 19:48 打包 v6.8-dev 内部包（回退后的构建；已被 §17 的 20:02 构建覆盖）

- `python tools/pack.py v6.8-dev` → `dist/internal/v6.8-dev.apks`（2,158,775,105 B，sha256
  `02c5c44c6c847b70…`）+ 同名 `.manifest.json`；自检 PASS：harness 1,477,692 B、sha256
  `885c17720bf928e3…`，251 单测通过。`dist/MANIFEST.md` 已由 `python tools/inventory.py --dist` 更新。
- 打包前重启一次，清掉原来说要做但用户叫停的内存探针；未再改命中逻辑。

### 17) 20:02 音效块与 v6.7 逐字节相同；修 AAudio worker 退出后永久无声

- 对照 `dist/release/v6.7` 的 harness：`labsndrep` 块在当前和 v6.7 都是 453,366 字符、
  sha256 `ee30c42ef430c728…`，**逐字节相同**（C 源、PCM、MUTE 表、`clientNum==0` 判定都在内）。
  所以不是这轮把音效源码改坏，也没有残留探针在块里；与 v6.7 不同的只有 LAN 的 `lablanfix`。
- 但真机确实无声：回退构建进对局后 `labSndRepState.ok:true`、`enabled:true`，`0x40a4a90` 有
  `attacker ps+0x2c0==0` 的伤害调用，`snd_hit` 没增长；C cell `+0x74 stop=1`、16 个 voice 全 used，
  audio worker 已退出。重启后菜单 `+0x74=0`；强制置 1 再调已有 `snd_start()` 返回 0，1s 后 stop=0。
- 修：`ensureLive()` 在原命中/击杀判定通过后，如果 `api.enabled` 且 `cell+0x74==1`，就调已有的
  `start()`，成功才继续 `playHit/playKill`（`state.restarts` 计数）。不动 `clientNum==0`、
  12/80ms 去重、原音屏蔽。
- 门禁 PASS（251 单测，ABI 127）。`python tools/pack.py v6.8-dev` 重打内部包：harness
  1,478,249 B / sha256 `11dabfb07d0ca381…`；包 2,158,774,548 B / sha256 `f14bb21de3…`；已覆盖安装
  并重启（50s `boot-ok`，`dev:false`）。

### 18) 21:24 联机命中音效、假“正在应答”（21:44 后进入 §19）

- 真实 LAN 客机会话：20:47–21:14 的 `labSndLanProbe` 记录到 582 条 `0x40a4a90`；本机
  `clientNum` 先后是 3、1（单机为 0），`lc=1` 的 12 条里 attacker==lc 的 0 条（52 条「自己出手」
  全在 lc=0 的单机段），但 4 个本地命中 alias 中 `78dc…` 27 次 / `d15c…` 18 次。仅把 damage 入口
  的 `==0` 换成 dynamic localCN 时，临时分支 hits=0、kills=8——所以客机命中不能只靠 damage 入口。
- `snd_replace.js`：读 `0xe9b48d8 → +0x107a70 → +0x2c0` 当场的 localCN，**不缓存**；
  击杀 `x1` 改为与该值比较。新增 `Interceptor.attach(cm.snd_alias_voice)`：在已替换的 C alias 入口里
  对 4 个命中 alias（先比较 id，再被静音）触发原本的 `playHit()`，沿用 12ms 去重与 `ensureLive()`；
  `state.aliasHits` 计数。damage 入口仍保留（改为 attackerCN==localCN），与 alias 共用一个
  `lastHit` 窗口，不会双播。
- 假“正在应答”：主机过局后 runtime `labLanHostWanted=true`、`partyActive=0`、`canRespond=0`、n=1，
  旧 `safeCanRespond()` 仍因 hostWanted 返回 true。改为 `(hostWanted && g_party+0x51ec9 active) || lanCanRespond()`。
  **过局后 party 本体确实没了（n=1），本轮只消掉假的“正在应答”，没有修回丢房；guest 等 host 逻辑未改。**
- 门禁：`python tools/check.py` PASS，254 项单测，ABI 127；harness 1,482,262 B /
  sha256 `21bc1edebf3e4c06…`（只在 `work/tmp/clean_check`）。按当时用户要求**未安装、未重打 dist**；
  设备仍是 §17 的 1,478,249 B 构建。

### 19) 21:44–21:59 用户否定重试；join-wait 全跳过并重新安装，但**根因仍未定位**

- 用户反馈：要么第一下就能进、要么连续 10 次都“无法连接到主机”；重试没有意义。已**删除** §18 的
  `labJoinRetryTick` / `labJoinRetry` / scan 清理和对应测试（`src/lua` 回到无重试逻辑）。
- 本机复现：对同一个扫描到的房间用正常命令通道 join，约几秒后仍弹“无法连接到主机”。
  runtime：`0x1244d24` 返回 1（join 请求被接受，0x2447de4 也被调用），但 `0x200177c` 的
  新日志一条都没有——**失败路径根本没走到 join wait**；直接调用 `0x200177c(0)` 则日志正常
  （`state 1; wait skipped`、second wait 0 loops）。所以旧 join-wait 判断不是这次失败的断点。
- 另外 runtime：失败后 `0x17e3698(0..2)=1`、`0x17e3698(3)=2`；旧逻辑只读
  `0x565bf40` 的 state25 表，和原循环的判据会不一致。改 `src/js/lan_fix.js`：先调
  `0x17e3698(lc)` 记日志，之后**无论 state 值都直接跑原 follow-up**（`0x20017f8` + 最多 500 次的
  second wait），不再调用原 `0x200177c` 的无限等待。新增 ABI `lan_join_wait_state`
  (`0x17e3698`, sig `0xa9be7bfd`) 与源码契约测试；ABI 127→128。
- `python tools/dev.py clean` → `python tools/pack.py --splits-only` → `python tools/dev.py install`
  成功（用户要求「打包重装」），随后 `python tools/lab.py launch` 并在约 50s 后 boot-ok。
  harness **1,480,042 B / sha256 `d2bc0dde48068ec4…`**；`check.py` PASS（254 单测，ABI 128）。
- **重装后同样 join 仍弹“无法连接到主机”，且仍无 `0x200177c` 日志**（只改了等待判据，
  该函数未进入）。`0x1244d24` 的返回是 1，不等于最终连通。下一步要从它之后的连接状态机
  （`0x2447de4`/`0x17f7a88` 轮询）找失败点；本轮不能宣称已修好。

## v6.7（对外发布，2026-12-17）· 根因修复：启动页状态展示 / 阵营 / LAN 过局与踢人

> 本版由 v6.6.3 开发线定版。发布产物：`dist/release/v6.7/WZM3.10-Next-v6.7.apks`
> （2,158,756,199 B，sha256 `4fcaca0f58539fffe364f10b49f511a5635f5d16856580c2ef7f6be665598569`）。

最终检查点：`python tools/check.py` PASS（258 项 Python 单测，ABI 117 项，11 条受控 baseline 补丁）；
harness 1,455,638 B / sha256 `549d1ba557205f54…`；`python tools/check_page.py` PASS。
本轮在用户明确说「安装吧」后多次覆盖安装；真实设备日志证据均已写进 §8/§9。

### 1) 启动页：删掉 90s 静默与轮转，按 CDNIStateString 显示真实阶段

- v6.6.2 的 90s 静默窗口（及其 5s 补丁）是兜底：quiet 会让 CDNI 状态显示旧值、蜂窝判断卡在旧值
  并提前可见「开始游戏」；quietFrom 还是只进不出的锁存。整段删除 quietFrom/ExitInstallStage/
  EnterFrontEnd 特判，`pollTick` 每 1s 采满 11 个 FIELDS 再渲染。
- 顺序仍保持 v5：`isCDNIFinished` / prompt / 2s 蜂窝提示成立 → `passPreloginFence()` 成功 → markReady。
  中途一度把 fence 提前到 600ms 同拍是误诊，已撤回（提前放行会让引擎转去联网更新检查）。
  `wzmPoll` 收到 o.ready 只置 modReady；等待显示真实秒数。
- 设备显示“4 config”的根因不是 CDNI 卡住：`pack.py --splits-only` 只重建 arm.apk，HTML 在 base.apk 里；
  此前多轮没跑 `clean_base.py page`，设备一直是 17:53 的旧页（quietFrom/轮转冻结显示）。
  本轮重建 base.apk 后 uiautomator 实测：2:校验缓存 8% → 5:获取环境配置 20% → 7:获取资源清单 27% →
  20:准备资源索引 73% → 23:进入大厅 83% → 24:空闲 87% → “开始游戏”。
  `#codeName` 用引擎 `CDNIStateString`（常见阶段译名，其余原文），`#sub` 显示原文；不再按 enum 数字猜名字。
- `q(field)` 回调 15s 超时会删掉 window 回调，防止慢设备长等时闭包/`__labQ` 只增不减；
  wzmPoll 保留单飞。
- `boot_match.lua` 的 `waiting-button` 不再每拍 return 非 nil：Lab.tick.due() 遇非 nil 就停，菜单按钮
  暂缺时后面的 wzm-resource/queue/once 会被一直饿死；改为返回 nil，下一拍继续检测按钮。
- 难度写早：`boot_match.start` 算完 state.difficulty 立刻 rawset `ProjectWZMMatchDifficulty`；
  `tickMatchStart` 先 rawset 再调 BotAssign。此前 BotAssign 包装读的是上一局/0 档，之后才纠正。

### 2) 多人阵营：原生 session 写入 + 保存，不靠 party_requestTeam 的假成功

- 根因：Android 上 Lua 发的 `party_requestTeam` 到不了 console handler，引擎每帧把 slot0 team 拉回 0
  （按人少边）；`lab.teamSide` 又是死字段，真正读的 lab.side 没持久化，PC hub 还是 0/1 反域。
- 新 CModule `lan_side_keep.c` 在 0x209f6f0 帧入口（Interceptor.attach，不是 replace）只在
  want=1/2、party active、team 在 0/1/2 且不等时调 0x1246bf0(party,0,want)；host 判断在 Lua sideTeamWant
  （AreWePrivatePartyHost 只在显式 false 才非 host，solo n<=1 也允许），不是自创的 0x51ec8 位门槛。
  JS 每拍还会检查两个 party（0x5da2db8、0x5d38d68）与账号槽 0x2100。CModule extern 的
  party/setter 是符号地址，已改为先写 8 字节指针槽（否则会把 party 首字当指针、把机器码当函数调）。
- `lab.side` 1/2 为唯一真值：PC hub side/sideSet 在边界正确映射 1/2 ↔ 0/1；裸改 team_side 也同步；
  `settingsSeeded` 从 gfx `team_side` 恢复；`clean_base` 的 gfx keys 已加 team_side。
- 修了一个实际会错的三处：`boot_match.start` 原来裸调局部 `assignBots`（nil 全局，报 attempt to call
  a nil value），改为通过 `ProjectWZMBotAssign`/`ProjectWZMBrAssign` 全局包装。

### 3) 人机伤害 → 1.5 倍

- `bot_damage.js` 的 `Math.round(d*2)` / multiplier / armed log 全部改 1.5；测试同步 40→60、30→45。

### 4) LAN 主机过局「没了」：lastSig 跨 VM 缓存 + 显式 hostWanted

- 初版曾把 `safeCanRespond()` 改成读 g_party active+host：过局后看似保住了，但用户关闭主机再开局，
  回来后 party 的 host 位仍 1 → 又显示「正在应答局域网」。party host 不等于 LAN 广播。最终改为
  `globalThis.labLanHostWanted===true || lanCanRespond()!==0`：Host 成功发 `lanhost:1`、Stop 发
  `lanhost:0`，JS 存 `labLanHostWanted`（跨 UI VM 活）；未点开启不会再被 party host 位复活。
- 新 UI Lua VM 地址常复用：`labLan` 的 lastSig/lastCmd 还在 JS closure，pushState 同 sig 直接 return，
  新 VM 永远看不到 ProjectWZMLanState；新 lab.lanCmdSeq 从 1 重发又会被旧 lastCmd 吞。
  新增 baseline `resetVm()`（只清 lastSig/lastCmd/扫描缓存/servers，不碰 hosting、native hook、磁盘），
  `labLan.tick` wrapper 在 labVmAt 变化时调用；host 由 hostWanted OR lanCanRespond 重算，不写盘。
- 新增两条受控补丁：`lan-party-host-state`、`lan-reset-vm-state`（共 11 条）。

### 5) LAN 踢人 / 访客误开局 / 阵营列表

- `lanPlayers` 带 idx/xuid/team；列表从 8 扩到 12 行并显示战术核心/特别小组；房主看到每行「踢出」
  （自己和 host 不显示）；只有 `iAmHost && !me && idx>0` 才发 `lobby_kick`。
- 新增独立命令通道 `lab.lanAdminCmd → boot_pump 的 queue "lanadmin:<seq>|op|arg" → JS`，避开
  baseline split(|)+clean() 的 200 字截断；kick 前用 party active/host、slot xuid、0x119561c(xuid)
  返回同一 slot 三重校验，全部对上才调 0x1457d00；错误的旧 slot 拒绝不踢。
- 访客点「开始游戏」不再走 local-create-match-lobby（会拆房主 party），提示等房主开始。

### 6) 其它根因（静态高置信）

- `br_infil.js` refresh 的 `}` 提前关闭函数，plNode 重新 walk 只在 IIFE 初始化跑一次；移回 refresh 内，
  注册表重建后能重新拿 plunder/noapache 节点并重置 plunderSet。
- `resource_manager.js` 的 omap remove 曾在泵线程同步做 access+c_unlink（FUSE），改 setTimeout 到
  定时器线程（list/install 本来就异步）。
- 新增 6 个静态回归测试：sideKeep 指针槽与 host 位、VM reset、kick 通道/UI、难度先后、br_infil 括号、
  omap remove 异步；把启动页契约测试改成 CDNI→fence→ready。

### 7) 仍未搬（不要误认为“整套 LAN 已搬完”）

- 老外的 lobby_set/poll（host 设置广播给 guest）、lobby_guest_stats（guest 用自机档案）、lobby_leave
  （guest 主动离厅）、max players 自动踢、BR LAN 全状态机，本轮没有做；都依赖各自未验证状态。
- 需双机人工验收：主机过局后不重点开启仍保持 party；换阵营后 team 不回 0；踢人后人数/xuid 正确；
  访客点开始不拆房；新 UI VM 后 ProjectWZMLanState 还在。不要盲装，未做新 runtime 验证。

### 8) 6.6.3 实机回归（runtime）：访客误拦 / sideKeep 3508 行 nil

- 日志：`body-error ...:3508: attempt to call a nil value`，`labBootStr` 第 3508 行是
  `if lab.gameMode=='mp' and not mpIsFFA(lab.mpMode or 'war') then`；现场 `labLanSideKeep={want:0,sets:0,frameSets:0}`，
  `sidekeep` 消息从未发出。`boot_pump` 对这个文件级 `local mpIsFFA` 的引用运行时为 nil；改调
  已 `rawset` 的 `ProjectWZMIsFFAMode` 全局（并保留 FFA 时不发 want）。
- 6.6.3 首版把 host 默认 false（`AreWePrivatePartyHost and ... or false`），而老外是 host 默认 true、
  只有显式 `h==false` 才 false，并允许 `host or n<=1`（solo 本地房也允许）发 want；另自创的
  `0x51ec8` host 位门槛在 C 帧钩子和 JS tick 都已被拿掉。三处一起导致 solo 选特别小组时 want 为 0。
- 访客守卫只看 `AreWePrivatePartyHost()==false` 会误拦本地单人房。改为先数真实真人（xuid>2^32），
  只有 `lanMembers>1` 且本机不是 host（lanHost 标记或 AreWePrivatePartyHost）时才显示等待房主；solo 放行。
- 验证：`python tools/check.py` PASS（257 项）；这条先前的 install 只在 §9 的 base.apk 重建之后才真正生效。

### 9) 6.6.3 二次实机回归（runtime）：启动页展示真正生效 / 停止主机后不复活

- 用户澄清：“状态显示是假的一样，一直显示 4，但是很快能进了”。上一轮把这句当成“启动流程卡在 4”，
  把 fence 提前到 600ms 同拍，是误诊：已撤回，仍等 CDNIFinished/prompt 后才 `passPreloginFence`，
  每秒全量 11 字段、无 quiet。
- “显示 4”的真正根因：`pack.py --splits-only` 只重建 arm.apk；`src/web/index.html` 在 base.apk 里。
  此前多轮只跑 splits-only，设备 base.apk 还是 17:53 的旧页（有 quietFrom/轮转），所以一直显示 4:config。
  本轮 `python tools/clean_base.py page` 重建 base.apk 后，uiautomator 实测：
  2:校验缓存 8% → 5:获取环境配置 20% → 7:获取资源清单 27% → 20:准备资源索引 73% →
  23:进入大厅 83% → 24:空闲 87% → “开始游戏”（本次 launch 到按钮约 65 秒，不代表每次耗时）。
  `#codeName` 取引擎 CDNIStateString 并译已观察阶段，`#sub` 显示原文；不再用 enum 数字猜名字。
- 用户反馈关闭主机、开一局结束后显示「正在应答局域网搜索」。因为 §4 的 party 位版本把任何 host party
  都当 LAN 广播。改 `safeCanRespond = labLanHostWanted || lanCanRespond()>0`：Host/Stop 成功在
  boot_match 里 `Lab.queue.push('lanhost','1'|'0')` → JS wrapper 置 `globalThis.labLanHostWanted`。
  这个标志跨 UI VM 存活；未开启则 false，停止后也不被 party host 位复活。
- 同次日志确认上一轮 sideKeep 修复生效：`wzm-side-keep want:2`、`party 5d38d68:0>2 ret:1`。
- 验证：`python tools/check.py` PASS（258 项）；`clean_base.py page` + `dev.py install` 成功（5 splits）。

## v6.6.2（开发中，2026-12-17）· 第二轮：启动页 / 键鼠热插拔 / 人机伤害 / 旧图 clamp

仍以 v6.6 为对外版，**未重打 dist 包**；本轮已覆盖安装 v6.6.2 并于真机复现 §0。检查点：`python tools/check.py` PASS，
249 项 Python 单测（0 skip），ABI 110 项；清理后 harness 1,440,305 B / sha256 `f27b696ae99af423663aba39506f120f11a197566e79d27079099d7657789e64`；
`python tools/check_page.py` PASS。

### 0) 多人「开始游戏」→ 大厅重载（2026-12-17 runtime 修复）

- 现场：点「开始游戏」后没有 `local-create-match-lobby:` / `local-match-lobby-created`，同一会话立刻
  `pump-lost` → `boot-ready`（大厅 UI Lua VM 重建）。`button_action` 的回调直接 `return start(menu)`，
  `start` 内的 Lua 异常从 UI 回调冲出，引擎把整层大厅重建。
- 修法：`button_action` / `button_action_disable` 两个回调统一走 `pcall(start,menu)`，异常转存
  `state.lastStartError` 并 `Lab.log('start-callback',...)`；若 `start` 已把 `state.phase` 置离 idle
  （hosting），回调返回 true 让状态机继续下一拍，不再被引擎当作按钮未处理。
- runtime 证据：同一窗口内，仅给 `start` 加 pcall 包装后，点击会走完
  `local-create-match-lobby:mp_mgl_rust:4:12:0:2` → `local-play:started:true:nil/plan:bots:team=2...` →
  `boot-ok:in-match`，`inGame=true` 且进入油厂多人对局。随后恢复/调整代码后全量 check PASS。

### 1) 启动页选项按钮

- 只改 `.optbtn`（右上「选项」按钮）：去掉金色描边/半圆角，改 Warzone 方键的黑色直角，
  `linear-gradient(180deg,#2B2B2B 0%,#1A1A1A 44%,#090909 100%)`，hover/active 保持黑灰。
  其它启动页元素/选项窗样式未动。Chrome 960×480 截图与 computed borderRadius=0 核对。

### 2) 键鼠：热插拔 / 失焦 / 启停竞态（static 根因，无新 runtime 证据）

- `kbm.js` 新增 clearHeld/resetInput：窗口失焦（新挂 `onWindowFocusChangedNative` 0x48a8058，
  ABI 已登记，原型 `(JZ)V`）、ACTION_CANCEL（act===3）、键盘/鼠标 deviceId 变化、stop()/install()
  都清 held/until/wheel/abs/used；stop()/install() 也清 msx/msy。旧代码在 Android 不补 keyup 时
  会留下 Alt 等卡键，使 hasFree 永真、active 永假，重插后键鼠全无反应。失焦钩子使 hook 数 8→9，
  focus 丢失立即 push 把 km.on 写 0。
- `kbmSync` 改为单排队合并：同轮多个 settings-save 不再各排一个 stop（beta5 日志同一毫秒 10 次 off）；
  timer 执行时重读 `status().armed` 和最新 cfg 对账，并用最新 gfx boot。stop 已 off 时幂等返回。
- `fps_cap.js` 的 labInMatch 只认 `local-play:started:true` 前缀（`false:<err>` 不再误置 1）。
- 指针捕获：每 1s 用 `hasPointerCapture()` 核对，丢了立即 re-request；每次请求重置 KBCAP.ok 的
  2.5s 安全阀；install 清 off/miss/fail。原安全阀只在首次成功后永久失效，已知 runtime 曾在 beta5
  出现 10 次 off / 捕获长时间未释放。
- 测试：`kbm_test.js` 88 项、`settings_runtime_test.js` 84 项，新增失焦清 held、stop 清状态、重复
  stop 幂等、0→1 / 1→0 同轮竞态、labInMatch 转入回大厅等。未改 source 过滤 / attach 仍放行原返回值
  （复合键盘 hypothesis）；需实体键鼠复验：按住 Alt 拔插、按住 W 拔、Home/通知栏再回、对局内快关键鼠开关。

### 3) 多人人机难度 / 伤害

- **难度串线（static 已证实）**：`boot_match.lua` 原来无条件 `state.difficulty=state.brDifficulty`。
  `part_br.lua` 一打开本地对局页就把 `lab.brDifficulty` 初始化为 0，Lua 的 0 为真，于是多人页选
  什么 `botDifficulty` 都被吞成 0=新兵（还随 BR 难度变）。现在 MP 用 `selection.botDifficulty` 并夹
  0..3，BR 才用 `brDifficulty`。`boot_core.lua` 在非 0 时持久化 `brDifficulty`，`boot_page.lua` 恢复，
  BR 选择不再重启回 0 再污染 MP。
- **用户要求：多人人机对本地玩家伤害 ×2**：新 JS 块 `labbotdmg`（`src/js/bot_damage.js`，BOOT 锚点，
  `setTimeout(0)` 排在基线 `0x40a4a90` prologue 校验之后）在 attacker clientNum 1..63、victim 是
  `labCombatState` 的本地球员（ent/ps）时把 x5 伤害 `round(d*2)`、上限 2000。只作用于非两张 BR 图的
  多人；bot 互打/玩家输出不动，需 `labCombatLocate` 定位（最多每秒一次）。首命中日志 `wzm-botdamage`。
  这是用户指定的产品行为，不是从 baseline 恢复到某个官方默认；官方 botDifficultyTable 没有 damage 字段。
- 测试：新增 `test_bot_damage.py`（5 条）和 `tests/js/bot_damage_test.js`（13 项假 Frida 行为），
  含 0 伤害、封顶、id 0 / 64、其它 victim、BR 两图、定位失败等边界。

### 4) 酒店 / 货船旧移植图

- **补回上游 bindless image index clamp（最高置信缺口）**：上游 202612170057 明确指出 2.11.3 转制图
  的 material texture index 超出 3.10 bindless image array（binding 294）。本项目原以为有
  `src/js/oldmap_clamp.js`，其实该文件早已不存在，运行时 stats 一直 `clamp:null`。本轮按上游
  完整移植：`gpu_batch.c` 的 `spv_clamp` / `w_sm`（`UMin(index & 0x3ffff, count-1)`；默认上界 208895），
  `gpu_batch.js` 的 vkCreateShaderModule 包装、vkCreateDescriptorSetLayout 的 binding 294 count 读取
  （M[40..44]、stats 的 clamp/clampCount/clamped/clampRejected/clampAllocFailures）和 wantClamp 门控
  （有旧图 + labGpu.json `oldmap_clamp` 缺省开）。没有旧图时原逻辑不变。
- 仍未定：`oldmap_allsurf`（全 surface 可见）与 `oldmap_umbra`（关 Umbra portal culling）默认仍在，
  是低帧率/局部露天的候选；`oldmap_cones` 的 +24 清零是酒店漏太阳光的候选。没有证据直接改默认值——
  需要真机 A/B（labOm.json 的 `oldmap_cones=1`、`oldmap_allsurf=0`、`oldmap_umbra=1`，后者已知可能丢房间）。
  clamp 的实际画面收益与是否引入 shader 拒绝要真机看 `wzm-gpubatch` stats：clamp:1、clampCount>0、
  clamped 增长、clampRejected 0。若用户说的「优化开启」是具体某个设置（线程优化/着色器质量/渲染倍率），
  还需确认；本轮没有把线程优化与老图材质挂钩。

### 5) 废料场 / 攻坚训练场（尚未移植）

- 结论：目前本机没有可用素材/配方，暂不做。`oldmaps.json` 只发布两张（货船、酒店），上游最新 bundle
  的 OLDMAP_REFS 虽写了 `mp_scrapyard_mobile` / `mp_shoothouse2_mobile`（攻坚训练场=SHOOT HOUSE），
  但没有 oldmap_*.bin 配方；旧 APK/material manifest 也没有这两张 zone 的可用文件。
- 代码支持是数据驱动的，接上需要：真实 oldmaps 条目 + 两个 bin/zone、`oldmap_install.js` B1 REFS、
  `lab_page.lua` EXTRA_MAPS 与下载页行；Shoot House 还涉及上游提到的 bindless clamp 加强。若拿到 iOS
  的 oldmaps.json/配方文件可再接线；详见 `reverse/findings/oldmap-newmaps-661-20261217.md`。

### 6) 证据/文件

- 只读调查：`reverse/findings/kbm-661-20261217.md`、`bot-damage-661-20261217.md`、
  `oldmap-quality-661-20261217.md`、`oldmap-newmaps-661-20261217.md`。KBM 文档新增 §12。
- 未安装/未重启设备；所有 runtime 结论都是旧日志。需人工真机复验：键鼠热插拔、多人难度（选战神/普通）、
  人机 2x 伤害、旧图 clamp/画面/帧率。

### 7) 仓库减噪清理（2026-12-17）

- 删除已无引用/被取代的旧文：`last.md`、`reverse/findings/README-old.md`、`docs/old/`、
  `docs/foreign/` 的 4 篇旧计划、`docs/OTHERWZM-202612132246.md`、`docs/PERF-AUDIT-2026-12-13.md`、
  `reverse/优化性能.md`、`reverse/findings/OLDMAP-INTEGRATION.md`、两份已失效的 engine 文档、
  一份旧官方闪退报告和 1 份逐字节重复日志。更新索引/死链与过期数字；12-17 的 findings 加「历史时点」标注。
- 删除旧实验材料：`archive/{workbench/scratch-20261212,web-page,tmp-archive,build}`、
  `tools/bin/ghidra/ghidra_11.4.3_PUBLIC`（750 MiB，现行是 12.2）、全部 `__pycache__`；
  `work/tmp` 清空（`adb.log` 被占用仍留，可忽略）。约少 1.2 GB / 7,300 个文件。
- 给 `AGENTS.md` 加「先看什么」：只默认读现行文档；CHANGELOG/reverse/archive 按主题查，禁止通读旧文。
- 压缩 9 个源文件的顶部历史长注（br_director.js、gpu_batch.js、pool_fast.js、lan_fix.js、kbm.js、
  settings_runtime.js、perf_stats.js、threads.js、boot_equip.lua）为「证据索引 + 硬约束」：
  harness 1,470,570 → 1,440,305 B（-30,265）；纯注释，不动逻辑。`python tools/check.py` PASS（249 项）。

## v6.6.1（开发中，2026-12-17）· 6.6.0 稳定性修复

本轮先在 5 份 6.6.0 日志上定位，再补静态/离线复现；未重打对外包（dist 的 v6.6 包不动）。
检查点：`python tools/check.py` PASS，241 项单测（1 skip），9 条受控 baseline 补丁；
harness 1,458,062 B / sha256 `345211ab4fc16cb3314f725f58a8c69453b36f41da8e665689405314322fda55`；
`python tools/check_page.py` PASS。真机为开发 split（非发布包）。

### 1) 启动页/启动链

- `resource_alldl.js` 的 CModule 模板用普通模板字面量：`alldl.c` 里的 `'\n'` 被 JS 变成真换行，
  C 编译报 `module.c:97 missing terminating ' character`，adC/ensureServer 两次失败。改
  `String.raw`（6.6.0 日志 37:303-305）；新增契约测试防回归。
- 启动页的「已等待 N 秒 / 引擎在询问移动网络下载」原来写进 aria-hidden 的 `#lab-shim`，用户
  永远看不到；移到可见 `.dock__note`，条件结束时清空。`CDNIStateString` 改每拍采样，
  不再 11 秒才碰一次 quiet 窗口；资源桥持续为 null 时第 3 拍后显示「未连接游戏资源桥」。
  改名的 `nameDirty` 在收到引擎确认的新名字后解除，防止迟到旧 state 回填。
- 上一轮 WIP 的 quiet 窗口、offline_start/alldl 等保持不变。

### 2) 战斗/多人

- **无限血量/伤害钩子**：`snd_replace.js` 先 attach `0x40a4a90` 改掉前 4 字节，baseline 的
  `0xd10683ff` 校验就失败，6.6.0 五份日志 23/23 `combat-hook-skip:prologue`。把 snd 的
  两个 kill hook 与伤害入口 attach 延到 `setTimeout(...,0)`，让同轮 baseline 先看到原字节。
  6.6.0 的 23 次 skip 是已证实根因。本轮重启后设备日志有 `combat-hook-ready`，
  `labCombatLocate().ok=true`。
- **0/0 人机**：删去三处「不足 1 就强塞 1 个敌人」的夹取（`lab_page.lua`、`boot_page.lua`、
  `boot_match.lua`）。设备上用同一 phase 机注入 0/0：`local-match-lobby-created maxPlayers:1
  want:1` → `match-start ... f=0/e=0` → `boot-ok:in-match`，并持续 InGame 到手动重启。
- **FFA 模式**：`dm`/`gun` 标 `ffa=true`，`assignBots` 与 `boot_pump.lua` 的镜像分支写
  Friendly=0/Enemy=0/FFA=总人数（`mpIsFFA`）；不再给 FFA 调 `party_requestTeam`。
- **固定人机**：新增「对局」页横条开关 `freezeBots`（`lab_page.lua`），贯通 `boot_page.lua`、
  `boot_core.lua` 的 settings JSON 以及 baseline 的 `COMBAT_DEF`/`COMBAT_DEFAULT` 受控补丁。
  `src/js/fixed_bots.js`（`labfixedbots`，挂 BOOT 锚点）对 `0x4070b64` 的 1..63 号 usercmd
  清 buttons / +0xf4 / +0xf5；两张 BR 图跳过。设备 0友1敌 + JS 开 freeze 后
  `wzm-fixed-bots state:on id:1`，`labFixedBots.frozen=1`，仍 InGame。UI 点击与重启持久化未按人工
  流程点验（字段贯通与补丁有测试）。
- **无限弹药只写枪械槽**：`combat-ammo-firearms-only` 受控补丁引入 `weaponClass 0x46c5720`，
  仅 1..6 类枪械槽写 `+0x64=999`，不再把护甲板等非枪槽写满（护甲板因果是现场假设）。
  已被替换的旧循环 `(c.ammo>=2)?15:15` 一并去掉。

### 3) 配装存储

- 新增 `store.continue` 预算续跑（已应用过时不再被 30/50 ms 预算截断）；`store.flush` 改
  `restoreAll(nil,true)` 全量恢复，解决新 UI VM 走 budget 时大量叶子停在默认/旧值。
- 引擎重置后最新值可再写回（删错误的 `store.live` 阻断），补两条离线 1400/100 叶子回归测试。

### 4) 局域网（P0，尚未双机验证）

- `lan_fix.js` 增加 6.6.0 缺失的 P0：`0x200177c` join wait 替换（state25 缺失时跳过等待并
  follow-up，最多 500 圈）、`0x1248954/0x1248a84/0x1248a8c` party-state reader 3 字节修补、
  `0x1e82754` / `0x1e93848` LUI 订阅错误非 fatal 补丁。原 3 个 party 修补保持原样。
  ABI 增 12 条，`labLanOut.joinWait=true / partystate=3 / subscription=true`（本机 runtime；
  无第二台设备，未验真正连上）。

### 5) 战区

- Rebirth 大厅上限从 50 改 48：baseline `lab310FixedSquads` 白名单没有 50，`reset` 会静默
  return、cfg[0]=0，人机不跳伞。`br_director.c` 清 `ka/kn` staging bbox 缓存；`brd_on_enter`
  在 `prev_pm` 更新前确认节点表就绪，不再吃掉 1→0 跳机边沿；匹配日志加 `cfg0`。
  6.6.0 无任何 BR 对局日志，以上为 static 修复，需 BR 开局复验。
- 购买站没有查到直接写入因果；若之前开着无限弹药，上面的枪械槽过滤是唯一源码路径候选。
- 最新 otherwzm 202612170057 的 brd 与 1212 逐行相同，无新跳伞/人机算法可搬；详细见
  `docs/foreign/20261217-DIFF.md`、`reverse/findings/br-660-20261217.md`。

### 6) 崩溃诊断

- 3 条受控补丁修 6.6.0 导出读错路径：tail 读 `LDIR+'lab310.jsonl'`、`crash/last.json` 读
  `LDIR+'crash/last.json'`（此前 5/5 为空），`labCrashSurface` 帧数 8→24。
- 5 份 6.6.0 去重 13 个独立崩溃，libgame+0x25f67a0 6 次；0x25f67a0 是 fatal error 出口
  不是根因，日志已无错误文本，未强归因。

### 7) 证据/限制

- `reverse/findings/{crash,gameplay,loadout,lan,startup,br}-*20261217.md` 和
  `docs/foreign/20261217-DIFF.md` 为只读调查记录。
- 设备验证为 OnePlus9（6058fbe3）开发 split 覆盖安装，保留数据；0/0、combat-hook-ready、
  固定人机 hooks 为 runtime。LAN 双机、BR 跳伞/商店、无限血量伤害数值 A/B 需要人按现场复验。

## v6.6（2026-12-16）· 对外发布（合并 v6.0.0-Beta6 ~ Beta9）

版本号从原计划的 v6.0.0-Beta6 直接定为 **v6.6**。内容为下面 Beta6~Beta9 四轮开发记录的合集：

- 改名写进引擎：`0x143e508` 注册钩子改默认名、`0x531819` 只显示名字；不再直接写已注册
  dvar 节点，不改设置/账户文件。
- 启动页「资源」页与选项弹窗重做、局域网主机修复、配装存储与补写稳定。
- 键鼠指针捕获、COD20 命中音效开关、MW2023 音效去掉 AAudio 失败后的原版回退。
- 清理运行期诊断写盘、减少重复保存与 tick 吞错。
- 发布清单：`tools/inventory.py` 从侧车读取 `harness_bytes`，`dist/MANIFEST.md` 的
  v6.6 行不再只有 sha、缺字节数。

**发布包**：`dist/release/v6.6/WZM3.10-Next-v6.6.apks`（2,158,728,732 B）。
`pack.py` 自检 PASS：harness 1,425,761 B，sha256
`8184e626503e89a625cc656b07c990ac01563b0902fc6aedf88c61f5e3b8c334`；
基线 v5.0.0-Beta8；`dist/MANIFEST.md` 已刷新。

门禁：`python tools/check.py` → **RESULT PASS**（225 项单测，1 skip；ABI 90 项）；
`python tools/check_page.py` → PASS。当前装机产物就是这个 harness；重启后两个玩家名
dvar 均为 `bronekox`，改名块启动 10.1 s 命中。

## v6.0.0-Beta9（开发中，2026-12-16）· 改名真正写进引擎 / 去掉音效回退 / 配装补写等菜单稳定

### 1) 改名：启动页和高级设置页共用一条引擎路径

- 新增 JS 块 `labname`（`src/js/player_name.js`，`GENERATED:labname`，挂 `JS_ANCHOR_BOOT`）：
  移植 otherwzm 202612150935 的玩家名逻辑。`0x143e508` 的注册钩子只在两个玩家名 dvar hash
  上把 x1 换成当前名字；`0x531819` 的 `"%s(%s/%s)"` 在自定义名字生效时把 +2 置 0，只显示
  名字。两个偏移已记入 `abi/3.10-cn.json`（format 串未对齐，登记所在页首 0x531818）。
- 启动时序：基线先读 `local-player.json`，两个名字 dvar 约 10~13 s 后才注册，注册钩子能命中。
  不再直接寻找/改写已注册的 dvar 节点。曾为兜底加过 `0x626ccd8` 桶表 + `0x143f1b0` 设值；
  真机反馈加上这段后控制设置被还原，且它绕过了引擎的注册流程，已整段删除。只改注册时传入的
  默认名和显示格式，不写设置文件/账户文件。
- 现场踩过的坑：`Interceptor` 是对象，不能按 `typeof === 'function'` 判断；QuickJS 不能
  `Number(BigInt(...))`。两处都会让整个块静默不执行或提前抛出。
- “NextUser” 作为未设置时的占位，不覆盖引擎默认名（老外 reset 语义）。
- 顺手去掉 `part_settings.lua` 里重复的一行 `NextUser` 判断；`player_name.js` 从 97 行简化到
  52 行，harness 减少 2,199 B。
- 删除 `boot_match.lua` 里旧的 `__labApplyName` 调用：它只换 UI 的
  `SOCIAL.GetPlayerDisplayName`，引擎仍拿默认名，且是改名时唯一的新增 Lua 包装。
- 统一名字规则：`boot_core.lua` 的 `Lab.cleanName`（去控制字符、脱字符、双引号和反斜杠，保留中文等
  UTF-8，最多 16 字）；启动页、资源桥、高级设置页和泵都按同一规则。启动页不再把不支持的名字
  静默丢掉后提示“已保存”；空名字会明确提示。
- `wzm` 资源 state 增加 `name`（`boot_page.lua` → `resource_manager.js` → 启动页）：
  启动页读取引擎当前名字回填输入框/localStorage，大厅高级设置页修改后，启动页也显示同一个。

### 2) MW2023 命中/击杀音效：去掉回退原版

- `snd_out.c` 删除 `failed` 标志和 AAudio 写失败时 `on=0` 的降级：用户开了替换音效，
  流错误只让写入线程退出，不把选择改回原版，也不再把原版命中/击杀层放回来。
  Beta7 加的“失败后让原版命中音效继续响”整段删除，开关仍只由设置里的 `hit_sound` 决定。

### 3) 稳定性与性能

- `boot_pump.lua` 的每拍钩子不再用裸 `xpcall` 吞掉异常：同一错误只报一次，经
  `Lab.log('tick',…)` 在下一拍以 `ui:tick:…` 回到 state.json；修好后自动清除。不再让
  一个被吞掉的 Lua 错误表现成“功能莫名失效”。
- 配装补写从“菜单刚切换就写”改为等主菜单稳定两拍、且 `top.onTop / not top.opening`
  再调用 `ProjectWZMReapplyEquipment`；`store.reapply` 原有的 phase/InGame 守卫不变。
  仍保留开局前 `ProjectWZMEquipFlush`。
- `part_settings.lua` 的 `setvGfxSet` 只有值实际变化才置 `pendingSettings`，减少画质/
  规则重放时反复生成并写 `local-settings.json` 的无效保存。
- 6.0.0-beta5 的 9 份日志里有 20 个独立的 `prev-crash` 时间戳：5 次落在
  `libgame+0x25f67a0` 的引擎致命错误出口，其余主要是 ART/boot/framework 侧，另有
  `libzgslppm` 非法指令、`libgame+0x4895eb8`（Present）和 AAudio/AudioTrack 线程各一次。
  日志没有错误码或错误文本，不能只凭调用栈证明都来自配装。本轮只修上面能对应的代码路径，
  不做无证据的删除。

### 4) 验证

- `python tools/check.py` → **RESULT PASS**（225 项 Python 单测，1 skip；ABI 90 项；
  harness `1,425,761 B`，sha256 `8184e626503e89a625cc656b07c990ac01563b0902fc6aedf88c61f5e3b8c334`）。
- `python tools/check_page.py` → PASS。
- 已用 `python tools/pack.py --splits-only` 重建 `unpacked/splits/arm.apk`，`dev.py clean` 后
  覆盖安装到手机（5 splits，保留数据）；重启 52 s 到 `boot-ok`（`dev=false`）。未重打 `dist` 发布包。
- 实机复验：当前会话 `wzm-player-name` 在启动 10.1 s 命中，两个 dvar 节点均为 `bronekox`；
  未再出现 `ui:tick` 错误。重启前后 `settings.3.cod22` 只差 6/9051 字节（2 字节字段 +
  末尾校验和），没有发生整份控制设置重置。
- 还待人工验证：启动页/高级设置页重新保存新名字后重启仍一致；开/关命中音效后重启仍保持选择。

## v6.0.0-Beta8（开发中，2026-12-16）· 启动页资源页 / 选项弹窗重做 / 致谢

### 1) 启动页选项弹窗（`src/web/index.html`）

- 去掉上下标题栏：左侧 Material 3 胶囊导航（蓝色选中态、蓝色焦点环），右侧主内容区，
  底部只保留一个「关闭」按钮；返回箭头和右上角 X 删除，Esc 直接关闭。
- 子页由「地图」改为「资源」：基础资源管理（内容包下载/暂停）、高清资源串流开关、
  下载全部高清资源（进度/暂停/继续/重试）、地图资源管理（经典地图安装/移除）。
- 关于页新增「致谢项目」：WZM Recomp（Takure）、WZM-yueye(pro)（月野枫溪）、
  WZM工具箱（Iris）。高级设置页的关于子页同步更新。

### 2) 资源页的数据与功能（新文件）

- `src/js/resource_manager.js` + `src/native/cmodule/res_bridge.c`：接管 libgame 的
  JsBridge.query/post 的 `wzm` 命名空间（static 偏移 0x25f4af4 / 0x25f4470，已记入
  `abi/3.10-cn.json`）。查询和投递都在 CModule 里排队，WebView 线程不运行 JS；其余
  命名空间（tos/sysReady/closeWebView…）原样转发。加载失败只打一条日志并让资源页显示
  「未连接」，不影响 harness 其余部分。
- `src/js/resource_pump.js`：泵里读 Lua 的 `ProjectWZMResJson`、处理页面命令。
- `src/js/resource_alldl.js` + `src/native/cmodule/alldl.c`：老外 [alldl] 与本地内容
  服务器的移植（全部地图高清细节下载到 `wzm_cdni/`，离线时由本机服务器应答
  cod-assets 请求）。
- `src/lua/boot_page.lua`：资源状态 tick（内容包清单、高清开关、名称命令）。CDNI 只在
  大厅菜单稳定 6 秒后查询，页面关掉后由 harness 置 `ProjectWZMResActive=false` 停止；
  内容包下载/暂停也只在这个稳定窗口里调用。
- `src/lua/boot_equip.lua`：启动时按存档的 `map_detail_dl` 决定 Prefetch mainHub 开/停。
- `src/js/oldmap_install.js`：状态增加中文名/大小，增加 refresh/remove 和 httpGet 导出。
- `tools/clean_base.py`：`map_detail_dl` 进入 GFX 白名单（只作为数值存档，不写 dvar）；
  新块只在 oldmap 组合里拼接，默认拼装字节不变。

### 3) 启动流程

- 资源校验完成后不再自动关闭 WebView：只发一次 `passPreloginFence` 让主菜单在后面加载，
  玩家点「开始游戏」才走原来的 closeWebView。否则资源页读不到游戏内内容包/地图状态。

### 4) 局域网联机（对照老外 202612150935，2026-12-16 续）

- 新增独立 JS 块 `src/js/lan_fix.js`（`GENERATED:lablanfix`，挂 `JS_ANCHOR_BOOT`）：
  老外 `js.js:2943-3032` 的 LAN party 修复移植。`0x145d304` 主机端完整版检查改返回 0
  （修 reason 36 /「需要完成游戏才能获得此内容」）；`0x119bec8` 成员移除跳过 slot<0/>=200
  并在调用原函数前修复 xuid 桶链空指针；`0x1246ecc` 插入成员前把为空的空闲链表头置成空环。
  三个偏移已记入 `abi/3.10-cn.json`。本包 libgame 没有老外 `0x5da2db8`/`0xbacf760`，
  lobby 设置广播、踢人、gueststats 没有照抄（未映射地址会直接读非法内存）。
- `src/lua/lab_page.lua`：移除 `GAME_MODES` 的「局域网」模式（旧存档 `lan` 归到 `mp`）；
  左栏在「加入房间」上方新增「局域网」页签。该页只保留主机开关、本机 IP/网络、主机状态、
  房间信息和大厅玩家列表（读 `alwaysLoaded.activeParty.members.<i>`，过滤 32 位 xuid 人机，
  显示房主/你）；原 `part_lan.lua` 整屏 LAN PLAY 页及其「局域网对战」入口删除，「加入房间」页
  只保留搜索房间和直连 IP。局域网主机限制为多人玩法；开启主机时允许 0 人机，房间上限显示 12 人。
- `src/lua/part_lan.lua` 删除、`tools/clean_base.py` 的 `PAGE_PARTS` 不再拼它；`tests/python/test_clean_base.py`/
  `test_kbm.py` 的允许块集合加入 `lablanfix`。
- `src/lua/boot_match.lua`：起图时若主机大厅 >1 个真人且正在局域网主机状态，跳过
  `local-create-match-lobby`（会重建 party 丢访客），改发 `local-play:lan-lobby-start:`
  （对齐老外 `defaultLua:816-841`，`br_director.js` 已有消费分支），并把多人房上限设为 12；
  停止主机改发 `xstopprivatematchlobby`，1 秒后在主菜单重新 `xstartprivateparty`；
  重复点开启主机直接返回，避免重建大厅。
- 新增 `docs/foreign/202612150935-MERGE.md`（合并/未合并清单）与 `tools/ref_bundle_extract.py`
  （只读解包参考 bundle 到 `work/tmp/ref-<build>/`）。
- 清理：删掉 `boot_match.lua` 里已经走不到的旧 `gameMode=='lan'` 分支/`isLanHostMatch`，修正过期注释，
  删除临时解包目录与各目录 `__pycache__`。

### 5) 配装存储（从 5.0 线继续收口）

- `src/lua/boot_equip.lua`：NonGame 关键词收窄为老外最新 `operator/loadout/customization/weapon`
  四类（`defaultLua:343-346`）；回放旧存档时也按同一白名单过滤，旧脏字段不再写回引擎。
  树重放键顺序固定（数字升序、字符串字典序）；reapply 增加 `CONDITIONS.InGame()` 门控。
- 新增 `ProjectWZMEquipFlush`：`boot_match` 在 `phase=='start'`、写 MatchRules 之前做一次不受
  2 s 节流限制的 50 ms 预算补写，避免规则缓冲与档案错位（`reverse/findings/analysis/equipment-diff.md` §4）。
- `src/lua/boot_local.lua`：补回老外 `gfx.lua:6286-6292` 的 `LOADOUT.MobileValidatePerkPackage`
  置空，保住自定义技能包（索引 5..9）。
- 新增/更新测试：`test_equipment_tree.py`（NonGame 收窄、旧行过滤、flush）、`test_upstream_merge.py`、
  `test_lan_fix.py`；`test_boot_split.py` 登记 `local-gunsmith`/`equip-store` 两个块体变更原因。

### 6) 验证

- 最终门禁：`python tools/check.py` → **RESULT PASS**（217 项单测，1 skip；ABI 88 项；
  harness 1,422,037 B，sha256 前缀 `5320fa8ff9bb6221`）；`python tools/check_page.py` → PASS。
- 启动页/资源页此前已装机到 `boot-ok`；本轮 LAN 与配装改动**尚未装机/设备验证**（需要两台设备
  实测：主机开启→对方搜索/加入不弹完整版/不闪退、开局访客不被踢、自定义技能包配装开局不闪退/不报
  「读取比赛规则失败」）。

## v6.0.0-Beta7（开发中，2026-12-15）· 最终清理 / 失败路径加固

本版不新增玩法，只做发布前清理和失败路径加固。门禁：`python tools/check.py` → **RESULT PASS**
（210 项 Python 单测，1 skip；harness 1,367,961 B，sha256
`6352b923ff48ce5a33dcfb4f6f6fdb1316bc8ba9d2c017d6a2d0d60befe69406`）。

### 1) 去掉运行期诊断 I/O / 调试包装

- `src/js/oldmap_install.js`：经典地图 B1 探测不再在启动 1.5 s 后写
  `/sdcard/Android/media/<pkg>/oldmaps-probe.json`，也不再每次启动打 `oldmap-probe` 日志。
  检测结果仍只放内存（`ProjectWZMOldMapsFound` / `labOmProbeReport`，B4 用后者选 root）。
- `src/lua/boot_local.lua`：删掉 `ProjectWZMDvarWrites` 诊断包装（它会替换 Dvar 函数，
  并把前 50 次引擎写入连 traceback 存进全局）。`reset()` / 本地模式行为不变；
  `tests/python/test_boot_split.py` 的 `CHANGED_BLOCKS` 已登记原因。
- 设备上旧的 `oldmaps-probe.json`、`oldmap-install.json`、`labpump.txt` 一并清理；
  当前包不再生成这些旧诊断文件。

### 2) AAudio 失败不再把原音静音

- `snd_out.c` 的写入线程遇到 `AAudioStream_write < 0` 时设 `failed=1`、`on=0`，清空排队 voice
  后退出。`snd_alias_voice` 随之为原版命中/击杀放行，`snd_set_on` 在本进程内不会再把失败状态
  改回开启。旧行为是线程死了但 mute 还在，会表现为「替换音没了、原版命中音也没了」。
- 正常路径（启动、开关、切歌、暂停）不变；流失败只影响本进程的替换功能，需重开进程才重试。

### 3) 键鼠热路径清理

- `src/js/kbm.js` 的 GameActivity handle 比较改用 `NativePointer.equals`（无 `equals` 时退回字符串），
  不再每个键鼠事件都 `toString()` 分配字符串；设备已确认 `ptr(0).equals(ptr(0))` 可用。
- `PointerIcon` 设置那段 JNI 调用增加 try/catch，失败只写最多 5 条 `pointerCapture` 日志；
  指针图标接口异常不会再打断键盘/鼠标输入或弄崩游戏。

### 4) 检查与产物

- `python tools/check.py` → PASS（210 项单测，1 skip）。
- `python tools/pack.py v6.0.0-Beta7 --release` → 自检 PASS：
  `dist/release/v6.0.0-Beta7/WZM3.10-Next-v6.0.0-Beta7.apks`（2,158,659,558 B）。
- 设备复验：Beta7 安装后启动到大厅；`sndrep-ready ok:true`、键鼠 block `ready/armed`、
  `ptrEquals:true`、在线开关 `labSndRep.setEnabled(false/true)` 正常；旧地图仍能被内存探测发现
  （本机 2 张），且 `oldmaps-probe.json` 不再生成。

## v6.0.0-Beta6（开发中，2026-12-15）· 键鼠指针捕获 / COD20 命中音效开关

本版处理键鼠在屏幕边缘无法继续转向、光标不隐藏的问题，并把 MW2023 命中/击杀替换做成可关闭的
设置项（默认开）。门禁：`python tools/check.py` → **RESULT PASS**（210 项 Python 单测，1 skip；
harness 1,368,367 B，sha256 `2bc6bc542be5367d07b62c2a98c613386420ef76e4b2d61e3ca7861410e9edcb`）。

### 1) 键鼠指针捕获（`src/js/kbm.js`）

- 移植上游 otherwzm build 202612150935 的 `[kbmcap]` / `[kbmcap3]` / `[kbmcap4]`：对局内把
  `wzm.KbmCapture`（772 字节 dex，`InMemoryDexClassLoader` 加载、`RegisterNatives` 绑定 JNI
  回调）设为焦点 view 的 `OnCapturedPointerListener`，再 `requestPointerCapture()`。系统捕获后
  隐藏光标并只送相对位移，鼠标到屏幕边缘不会停转，也不会拉出系统手势区。
- 从 GameActivity 输入 native 的 arg1 拿 activity，保存 `NewGlobalRef`（按 handle 变化更新）；
  焦点 view 取 `decorView.findFocus()`，没有焦点时把 decor view 设为可聚焦并 `requestFocus()`，
  否则 Android 的捕获位移无处投递。
- `stop()` 通过 `libart` 的 `JNI_GetCreatedJavaVMs` 拿当前线程 env（必要时 attach），释放捕获
  并把光标恢复成普通箭头；无捕获成功时退回 `PointerIcon TYPE_NULL` 隐藏光标。
- 安全阀沿用上游：捕获后 2.5 s 没收到位移就释放，下一次鼠标移动再试；连续 3 次才本进程停用
  捕获，防止光标被永久卡在捕获态。
- 设备证据（2026-12-15，OnePlus LE2110 / Android 15）：注入 SOURCE_MOUSE 后 Android
  `InputDispatcher` 记录 `Request to enable Pointer Capture from: …MainActivity`，应用日志出现
  `pointer capture ready`、`pointer captured (match)`；无真实鼠标时超时释放路径也正常。实鼠标
  位移需测试者做最终确认（本机测试时未接 USB 鼠标）。

### 2) COD20 命中音效开关（`src/lua/part_settings.lua`、`src/js/settings_runtime.js`、`src/js/snd_replace.js`）

- 设置页「高级」子页、线程优化下方新增「COD20 命中音效」，gfx 键 `hit_sound`，默认 **开**。
  关掉后恢复原版命中/击杀音效，且立即生效。
- `labgfx` 新增 `sndSync(gfx)`：每次 settings-save/冷启动把 0/1 交给 `labSndRep.setEnabled()`；
  缺键按开处理。`labSndRep` 由布尔值改为带 `setEnabled()`/`enabled` 的对象，冷启动默认值不变。
- C 侧 `snd_out.c` 增加 `snd_set_on()` 与 `snd.on`：关闭时 `snd_alias_voice` 放行原函数，
  `snd_hit`/`snd_kill` 不再触发替换音；音频线程也会清空已排队的替换 voice，避免尾音残留。
- 新增/同步测试：设置页默认高亮与开关写入、`gfx_extra()` 白名单包含 `hit_sound`、
  `settings_runtime_test.js` 覆盖缺键默认开/0 关/1 开、`test_kbm.py` 校验 dex 与捕获接线。

### 3) 检查与产物

- `python tools/check.py` → PASS（210 项单测，1 skip）。
- `python tools/pack.py v6.0.0-Beta6 --release` → 自检 PASS：
  `dist/release/v6.0.0-Beta6/WZM3.10-Next-v6.0.0-Beta6.apks`（2,158,667,344 B）。
- `docs/KBM-PORT.md` 增 §11 记录捕获实现、证据等级与实鼠标待验证项；
  `reverse/findings/research/snd-deep.md` §10 记录开关与 C 侧门控。

## v6.0.0-Beta5（开发中，2026-12-15）· MW2023 命中/击杀音替换 / 音频运行时稳定化 / 清理探针与测试废料

本版把 MW2023 的命中与击杀确认音以运行时方式替换进 WZM，且不依赖设备上的临时文件。
门禁：`python tools/check.py` → **RESULT PASS**（208 项 Python 单测，1 skip；harness 1,354,059 B，sha256 前缀 `ddc814d8c6914fed`）。

### 1) 命中/击杀音替换

- 新增 `src/js/snd_replace.js` + `src/native/cmodule/snd_out.c`，始终编入默认 harness：
  - 本地命中：`damage_entry`（0x40a4a90）的 x2 攻击者实体 → `ent+0x168` 取 ps → `ps+0x2c0`
    的 clientNum 为 0；12 ms 去重。
  - 本地击杀：`obit_notify_2`（0x1caa2b8）/ `obit_notify_4`（0x1cab868）的 x1 为攻击者
    clientNum；80 ms 去重。
  - 原音屏蔽：`0x250b2f0`（唯一的 alias→voice 收口）替换为 CModule 函数，按
    `alias+0x08 → asset+0x08` 的 assetId 只跳过命中/击杀候选，其余调用原函数。
  - 命中候选：`2381426184993ea7`、`3176a4d4211be580`、`78dc2f3b10c21f66`、`d15c6989b1613300`；
    击杀候选：`fb14386cef72dfa0`。
  - `3a2f93fd0cf25ba8` 与 `weapon_iw9_ar_acharlie300_plr_sup` 共享 source 链（p0 45a7→6e16），
    是这把枪的 fire layer；静音会让该枪枪声消失（2026-12-15 真机），因此保留。
- 音频输出不再走 AAudio data callback：本机 Android 14 legacy 路径上，JIT 回调会被系统 CFI
  检查以 SIGTRAP 终止；改为独立 AAudio 流 + `AAudioStream_write` 阻塞写的 C worker 线程。
  16 个 voice 槽、512 帧/写；PCM 为 s16 48 kHz mono，构建期 base64 内联进 harness。
- 音量：hit 2.2 / kill 2.4 增益 → 0.8/1.5 软限幅 → 峰值归一 0.98 后量化 s16，C 侧按 1.0
  播放；2026-12-15 用户确认响度足够。
- CModule、PCM 内存和状态盒在 AAudio 启动前就挂到 `globalThis.labSndRepState`，防止音频线程
  访问已被回收的 JIT 代码/缓冲区。

### 2) 稳定化与清理

- 删除 `src/js/snd_probe.js` 及其 `LAB_SNDPROBE`/`labsnd` 构建接线；临时分析脚本、JSONL 日志与
  外部 PCM/配置均移除，设备 media 目录不再需要 `sndprobe*`/`sndreplace*`/`kf_mw2023*.pcm`。
- 运行时不再读写 `/sdcard` 音频或配置，也没有周期性写日志/心跳；只保留一次 `sndrep-ready`
  启动事件（失败为 `sndrep-fail`）。
- 新增 `src/audio/kf_mw2023_hit.s16`、`kf_mw2023_kill.s16` 与 `src/audio/README.md`；
  `tools/clean_base.py` 增加 `B64_INCLUDES`/`/*__B64_INCLUDE__:...__*/` 内联机制与「音频内联」校验。
- `abi/3.10-cn.json` 登记 `snd_alias_to_voice`、`obit_notify_2`、`obit_notify_4`（首字 sig +
  运行时证据）；`src/native/README.md`、`reverse/findings/research/snd-deep.md` §10 与
  `audio-ui.md` 同步最终实现和 CFI 结论。
- 测试同步块 allowlist 与 C 占位标记清单；`clean_base` 的 C/音频内联检查通过。

## v6.0.0-Beta4（开发中，2026-12-14）· 键鼠重启用 / 人机调优 / 启动页加固 / 性能尺子 / Vulkan 批处理 + 位图字符串池

本版按上游 `ref/thirdparty/otherwzm/wzm_bundle_202612132246.json` 重做键鼠，并处理战区人机、
启动页与性能，并落地两块真正的底层优化（Vulkan 绘制批处理、字符串池位图分配器）。
门禁：`python tools/check.py` → **RESULT PASS**（170 项 Python 单测；harness 896,283 B，sha256 前缀 `0ce7eb3d57c85bba`）。

### 1) 键鼠重新启用（上游 202612132246）

上一版 parked 的根因是「无手柄时引擎不执行控制器 poll」。上游 1930/2030/2130 三版补的正是这个：
在 `0x4893c38`（Paddleboat 状态）的两个精确返回点（poll 的 `0x25f4244`、`IsControllerConnected` 的
`0x25f321c`）把 controller 0 回答成「已连接」，并在输入类型 `0x139eb70` 上把 controller 0 回答成 2（手柄）。
本版按上游原文移植：

| 改动 | 位置 | 证据 |
|---|---|---|
| 新 C 源码（含 type/stat/look/prompt 四个新函数） | `src/js/kbm.js` 的 `KBM_C` | 与 bundle `kbm` 字段逐字节一致（测试对账） |
| 新增 hook `0x139eb70`（输入类型） | `install()` | static：函数体返回 2/1/4 |
| `KMO` 增 `n_type:608` / `last_type:612`，`size:616` | `src/js/kbm.js` | 与 C 的 `struct KM` 同源 |
| 键位提示文字 `km.txt`（默认关，`kbm_prompts=0`） | `texts()` | 地址 static / 语义上游 runtime |
| 鼠标无相对轴时回退绝对坐标求差 | `onMotion` | 上游 kbMotion，老 Android / 注入事件 |
| 去掉 parked 分支与 `labKbmForce` | `boot()` | 设置页「启用键鼠」=1 即 attach |

`abi/3.10-cn.json` 新增 5 条（`input_type` / `is_controller_connected` / `paddleboat_status_veneer` / `pad_poll` /
`prompt_invalidate` / `prompt_phase_flag` / `rendered_pitch` / `pad_state_struct`），共 69 条时 PASS。
设备现状（大厅）：`armed:true, hooks:8, used:true, gameType:4` —— 正是上游 2130 修的那个「待启用」状态。
对局验证步骤见 `docs/KBM-PORT.md` §10.2。

### 2) 战区人机（bot）

- **tick 不是 200 ms**：导演挂在泵上，泵稳态 600 ms（`labTickDelay` 里 `via==='pump'` 返回 600），
  接线壳的 `>=200` 门永远不成立；本版把接线壳改成 250 ms 并在注释里写清它实际受泵节流；
- **打开人形化层**（`humanbots:true`）：战术冲刺、开镜、左右拉枪、不停火（`0x21efd58`，ABI 已 static 固定）；
  MP 仍受 `hb_cfg[9]/[10]` REALISTIC 门控，BR 不受影响；
- **死亡掉落扫描默认关闭时彻底跳过**：新增 `brd_dd_enable()`，drops 关时不再每 bot 每秒走 15 个武器槽
  （`0x3f97164` / `0x46c5720` 每 bot 每秒各一次，纯浪费）；
- **每 client 每帧的路径点表复扫改为 200 ms 缓存**（`brd_nodes_live`）：120 client × 30~60 Hz 的读降到 ≤5 次/秒；
- **每 bot 每帧的弹簧积分按睡眠阈值跳过**：`brd_rand` 12 → 2 次/bot/帧，弹簧积分只跑 2.5% 的帧
  （离线 float32 20 万帧对账：过冲最大偏差 0.0018°，是交战抖动 ±0.08° 的 1/40）；
- **动作更丰富**：脱战蹲起 / 走位小跳（5~11 s 随机）、跳跃间隔随目标距离、换弹前后 300 ms 停火；
  只用既有已确认命令位，`hb_cfg[7]` 关掉即全关。

### 3) 启动页加固

- **`assets/bootstrap/offline.js` 由本项目接管**（`src/web/offline.js`，`clean_base page` 一起换）：
  删掉离线时 1.4 s 提前发的 `passPreloginFence` —— 我们自己的页面文档早就写过，提前放行会让引擎转去
  自己的更新检查，卡在「正在连接更新服务器」。保留藏遮罩 + 3 s 跳进度页。
- **`base.apk` 重建补上 4 字节对齐**：Android 11+ 要求 `resources.arsc` 不压缩且 4 字节对齐，
  原来 `cmd_page` 用裸 zipfile 重打，装包直接 `Failure [-124]`。现在 STORED 条目走
  `repack_harness.aligned_info`（与 zipalign 等价的 0xd935 padding）。
- **启动页查询收敛**：每秒 10 次 `jsBridge.query` 改成「`isCDNIFinished` 每拍 + 其余 9 个字段轮转」
  （实测每拍 2 次，约 -82%）；`window[cb]` 回调不再泄漏；`window.onerror` 不再吞异常，改记
  `__labErr` + `LABBOOT error` 控制台行；关键状态变化打一行 `LABBOOT {...}`（供 adb logcat 分诊）。

### 4) 线程优化真正落地

原「高级 > 线程优化」只写 `config.json` 的 `sched`，由基线在**下次启动**把后台线程挪到小核；
游戏线程一个都不碰（d79c 的实测记录：全锁大核会让帧率抖 30-45）。本版新增 `GENERATED:labthr` 块：

- 立即生效：给 `WZM_Main / Present / Backend / RenderThread / WorkerN / PSO WorkerN / Thread-N` 提 nice 到 -10
  （权限不够就记 denied），并把每个线程的 `Cpus_allowed_list` 打进日志；
- **不写 affinity** —— 真机 OnePlus 9 上主线程本来就是 0-6，绑核只会与 EAS 打架；
- 后台线程下沉仍由基线负责，本块不重复做。

### 5) 性能尺子（默认关闭）

`src/js/perf_stats.js` + `src/native/cmodule/perf_stats.c`（`GENERATED:labperf`）：present `0x2e15268` 的
只读帧时间遥测 + 可选 ADPF。真机首次结果（大厅）：CModule 编译成功，p50 33.5 ms / p95 37.8 ms，
`renderer+0x39f bit3 = 0` → **引擎走 `vkQueuePresentKHR` 直连、不经 SwappyVk**，所以 swap interval 调参
在这个配置下没有意义（详见 `docs/PERF-CMODULE.md` §9）。ADPF `createSession` 返回空，待定位。

### 6) 同时修掉的一个真 bug

`src/lua/lab_boot.lua` 的 `__labApplyGfx` 闭包用了 `Lab.pageModule()`，而 `Lab` 在文件后半段才 `local`，
于是读到了全局 `Lab`（nil）→ LUI 抛 `attempt to index global 'Lab'`，引导体每拍重试。
现在 `local Lab` 前移到 chunk 顶层（放进 `do` 块里也不行：`Lab={}` 仍会被 LUI 当成创建全局变量）。

### 6b) 退局回大厅"UI 恢复慢"的根因（2026-12-14 追加）

- `fps_cap.js` 把 `__labInMatch=1` 追加进 `labSettingsLua` 后**从不撤回**，回大厅新建的 UI VM
  会带着这个过期的 1；`lab_boot.lua` 又只信它，于是把大厅误判成局内 → 装最小泵（只有 HUD）、
  不恢复大厅页面 → 选择模式按钮不生效、人物不显示，直到下一次引擎重建 VM 才恢复。
  修两处：`lab_boot.lua` 以 `CONDITIONS.InGame()` 为准（可调用时 true/false 都覆盖）；
  `fps_cap.js` 在 boot-ok 清 `labInMatch` 的同时把追加的那句撤掉。
- `fps_cap.js` 不再改 `0x29afb6c`（setScreenRefreshRate）：面板被压到 60 Hz 时退局会多一次
  显示模式切换（真机实测 `mActiveSfDisplayMode` 为 60）。现在只留帧率目标。

### 6c) Vulkan 绘制合并的 shader 门禁修正（2026-12-14）

首测（262,570 次 draw）发现按 `DrawParameters` 整条链拦（Capability 4427 + BuiltIn 4424..4426）
会把 262,568 次 draw 全拒掉（merged=0）。实际只有 `gl_DrawID`（SPIR-V BuiltIn DrawIndex 4426）在
合并后会变语义；`gl_BaseVertex/gl_BaseInstance` 来自每条 indirect 记录，合并不改变。改成只拦 4426 后：
大厅实测 draws=309,561、**merged=69,496**、badModules=0、badPipelines=0、crumbsDropped=614,441；
帧时间 `labPerf.status()`：p50=16.77 ms / p95=20.64 ms（大厅 60 fps），GPU 忙 72–73%。

### 6d) 回大厅等待前端重建时不再重跑整段引导（2026-12-14）

回大厅时引擎会新建 UI Lua VM，桥每 300~600 ms 重调一次引导体，直到返回 `boot-ok`。
完整引导体每次要跑 60~110 ms（`slow-callback` 真机日志），但等前端场景时真正需要重跑的
只有 `ensureLobby` 这一项。新增 `__labLobbyProbe` 短路径：完整引导跑过一次并返回
`waiting-lobby` 后，后续只调 `ensureLobby`；还在等菜单/场景时返回 `waiting-lobby`；
一旦 `ensureLobby` 绑上 `mapChoiceButton` 就返回 nil 落回完整引导，让后半段建立
`ProjectWZMMatchStart` / 开局处理器后再在末尾报 `boot-ok`。出错同样落回完整引导。
等待窗口内的 60~110 ms/次重跑消失。

注意：这一项只省等待期间的 UI Lua/CPU。引擎自己的前端场景加载（真机冷启动/回大厅实测约
7~10 s，随设备当前 CPU 负载波动）不归这段代码控制；同一份构建里没有改任何画质/分辨率设置。

### 6e) Vulkan 同管线重复绑定去重（2026-12-14）

`gpu_batch.js` 的 `vkCmdBindPipeline` 包装：绑定到当前命令缓冲已经绑着的同一图形管线时
直接返回（Vulkan 语义上重复绑同一管线是 no-op），不调驱动、不 flush 正在攒的 indirect draw；
因此引擎若在相邻 draw 之间重复绑同一管线，合批还能继续。别的管线照旧先 flush 再绑。
新增计数 `M[14]` → `labGpuBatch.stats().dupBinds`。离线门禁 161 项单测 PASS；真机 `dupBinds`
与合并率变化待下次安装后观察。无画质/功能削减。

### 6f) 修复 6d 短路径漏掉开局初始化（2026-12-14）

6d 第一版在 probe 里看到 `mapChoiceButton` 就直接置 `__labBoot310` 返回 `boot-ok`，跳过了
引导体后半段按 `mapChoiceButton` 建立的 `ProjectWZMMatchStart` / 开局处理器。真机表现：
大厅能显示，但「开始游戏」按钮灰色、点不动。修法：probe 在 `mapChoiceButton` 已挂时返回 nil
落回完整引导（见 6d 描述）。新增 `tests/python/test_lab_boot_wait.py` 防回归。重装后设备上
核对：`ProjectWZMMatchStart` 为 `table:idle`，开始游戏按钮恢复高亮。

### 6g) 局内跳过字体预缓存（`GENERATED:labglyph`）+ 渲染通道结构实测（2026-12-14）

- **渲染通道结构（runtime，真机对局中 GPU 时间戳探针）**：每帧 **26 个 render pass**，顺序固定：
  3×`1024×1024`（形状符合阴影级联，类型尚未逐项确认）→ `480×416`/`240×208`/`120×104`/`60×52`
  的多级缩小链（穿插 `480×416` 与一次 `64×32`）→ `960×540` → 3×`928×416` → `1856×832`。
  下一步按 pass 级 GPU 时间定位重头，而不是继续在配置层换算。
- **局内字体预缓存跳过**：按上游 WZM-RC52 的 `rt.c` 同址结论（`PreCacheGlyphs`：地图加载后
  约 3,500 个字形、每帧渲染一个 SDF 字形，前 40 秒卡顿源），新增 `src/js/glyph_skip.js`
  （`GENERATED:labglyph`，锚点同 `labgpu`）。只在 `labInMatch===1` 时用 CModule 小函数把
  `libgame+0x1cd9e08` 替换为返回 0 个 Lua 结果，回前厅 `Interceptor.revert`；前厅缓存/画面/
  功能不变。证据：正确 ELF 偏移反汇编首字 `0xfc1c0fe8`，入口 `bl lua_gettop(0x47d9c6c)` 后
  `cmp w0,#3`；字符串表 `0x53d633` 为 `PreCacheGlyphs`；`abi/3.10-cn.json` 已登记。
  门禁 161 项 PASS；真机对局中确认 `labGlyph.state='skipping'`（前厅 `armed`）。GPU 探针一次
  阻塞读曾把 harness 的 JS 桥卡死（游戏本体不受影响，重启恢复）；读取 query 必须带
  `WITH_AVAILABILITY` 且只读已提交范围，这条已写进 `docs/PITFALLS.md`。

### 6h) 对局内 GPU pass 实测（2026-12-14，详见 docs/GPU-PASSES.md）

- 128 帧 GPU timestamp：每帧 26 个 render pass 自身合计 **8.85 ms**，pass 之间 **3.58 ms**，
  首尾 span **12.44 ms**（timestampPeriod=52.0833ns）。
- 最重：p19 928×416 **3.69 ms**（~127 draw/帧，几乎每 draw 换管线，像主场景几何/材质），
  p25 1856×832 **1.51 ms**（全分辨率最终 pass，约 135 draw/帧），p3 928×416 **1.26 ms**，
  p8 928×416 **0.65 ms**；四项占 pass 总时间 80%。三个 1024×1024 阴影 pass 合计仅 0.96 ms。
- 隐藏计算：gap p16→p17 **0.75 ms**（~24 dispatch + ~17 barrier/帧）、p2→p3 **0.52 ms**
  （同为 compute 密集）；class1 msm 半速在 gap p1→p2，平均只占 0.058 ms。
- 所有 fill 命令（~140/帧）几乎都是已丢弃的 breadcrumb（crumbsDropped ~138/帧）；barrier 无空 barrier，
  不能简单删。图形管线 entry 名全是 `vs_main/ps_main`，下一步用创建调用栈 / SPIR-V debug 名定位
  compute 与 pass 的 shader。没有改任何画质/分辨率设置。

### 6i) 第二次对局复测：动态分辨率、compute shader 名与“没有可删的重复 pass”（2026-12-14）

- 新一局里引擎内部分辨率宽度在 480~672×416 动态伸缩；按 render pass handle 聚合 128 帧：
  p19 主场景 pass 5.194 ms（164 bind/130 条不同管线）、p3 1.462 ms、最终 1856×832 pass 1.428 ms、
  p8 1.114 ms；pass 合计 10.950 ms，首尾 span 14.718 ms。
- p3/p8/p19 的图形管线集合两两不重合，排除“重复渲染同一场景、可整段丢弃”的情况。
- 抓到 3 条可读的 compute entry 名：`opaque_classify_pass`、
  `vis_buffer_prepass_classified_waveops64`、`cluster_gen_tri_counts_classified`；
  采样内实际用到 71 条 compute pipeline，其余 68 条在启动期创建，运行期 tracer 抓不到名字。
  如需继续深挖 GPU-driven 计算链，需要一次启动期 tracer（需用户同意安装/重启）。
- 每帧 ~454 次 descriptor bind（连续完全相同的 0 次）、~29 次 vertex buffer bind、~32 次 index bind、
  ~27 次 viewport、~23 次 scissor；compute pipeline bind 约 13.7% 是连续重复（约 18 次/帧）。
  没有发现可以白拿的大块状态/命令冗余。CPU 8 核约 378% idle，GPU span 已接近帧预算。
- 没有改正式逻辑、画质或分辨率；仅新增文档与运行期测量。GPU 大头是主场景/前置场景/最终 UI
  这些真实绘制，进一步大幅降 GPU 必须动 shader/渲染算法或接受效果/时间上的取舍。

### 7) Vulkan 绘制批处理 + 半速计算（`GENERATED:labgpu`，默认开）

> 真机首测（2026-12-14，OnePlus 9 / Adreno 660）修掉四个 bug，并留下实测数据：
> - labgpu 挂点从泵里挪到脚本顶层 `log('script-start'…)` 之后：引擎建 Vulkan device 早于第一次泵，
>   挂在泵里会 mdi='device not seen'、wrapped=0（一次都不包）；
> - CModule 与每个 cell 必须挂在长期对象 `GB.keep` 上（否则 GC 回收代码页，WZM_Main SEGV_ACCERR、pc==fault addr）；
> - fps_cap 的 `typeof Interceptor!=='function'` 在 Frida 里恒为真（Interceptor 是 object），导致帧率上限从没装上；一并修好；
> - 实测大厅：mdi='already on'、wrapped=51、draws=142,011、**crumbsDropped=309,443**、badModules=92、badPipelines=2,774、
>   drawsKept=136,757、merged=0。即：crumbs 真的在丢，合并被 DrawParameters 黑名单挡住（本作几乎每个管线都声明了
>   gl_BaseInstance/gl_BaseVertex，合了会算错），half-rate 在大厅没有 compute 派发所以还是 0（留给对局验证）。

`src/js/gpu_batch.js`：上游 build 202612132246「gpubatch」的正式移植（同一份 libgame.so，偏移一致）。
这是本轮唯一真正动到 GPU 提交路径的改动，不是配置层：

| 做什么 | 机制 | 上游实测（Retroid / Mali-G77） |
|---|---|---|
| 绘制合并 | hook `vkGetInstanceProcAddr`/`vkGetDeviceProcAddr`，把 `vkCmd*` 换成 CModule 包装；连续、`drawCount==1`、同 buffer/stride/紧邻记录的 `vkCmdDraw(In)IndexedIndirect` 攒成一次 `drawCount=N`（≤1024）；任何其它 `vkCmd*`/`vkEndCommandBuffer` 之前先 flush，顺序不变 | 一帧 ~1300 次 indirect draw，其中 ~730 次可并；Mali-G77 不支持 `multiDrawIndirect`，所以上游一次都没合过 —— **本机 Adreno 660 的收益是 hypothesis，待 A/B** |
| breadcrumb 丢弃 | 4 字节、offset 0、data≠0、且反复打在同一个 buffer 上的 `vkCmdFillBuffer`（只给崩溃诊断用）直接丢；投票 >3000 才丢 | 交错 A/B 每帧 **-0.36 / -0.57 ms**，画面不变 |
| 半速 moment map | 按 shader 入口名分类，class 1（`cs_update_msm_prepass*` + 两条 dispatch 之间那次 `vkCmdCopyImage`）隔帧执行；parity 在 `vkBeginCommandBuffer` 锁存，帧计数来自 `0x209f6f0` | 每帧 **-0.40 ms**，截图不变 |

- **class 2（`cs_light_sensor*` / `cs_sample_neural_lightgrid` / `cs_del_sh_sample_lightgrid`）默认永久关闭**：
  上游在 Galaxy S21（Adreno 660，与本机同款 GPU）上开 class 2 直接整屏洋红 + 高光过曝。只有 `labGpu.json` 显式写
  `"gpu_halfrate":"3"` 才允许。
- 安全阀都是布尔闸门而不是降级：`vkCreateDevice` 里确认支持 `multiDrawIndirect`（`VkPhysicalDeviceFeatures` 第 36 字节）
  才置 `M[2]`；读到没登记的 `vkCmd*` 立即关合并（`M[13]`）并记一次；读 `gl_DrawID`/`gl_BaseInstance`/`gl_BaseVertex`
  的管线（`DrawParameters`）进黑名单不合并。
- 状态/分诊：`globalThis.labGpuBatch.stats()`（merge/mdi/merged/draws/crumbsDropped/halfSkippedDispatches/…），
  装完与每 120 s 进日志 `wzm-gpubatch`。开关：`/sdcard/Android/media/<pkg>/labGpu.json` 的
  `gpu_batch` / `gpu_crumbs` / `gpu_halfrate`（默认全 1）。
- 实现细节：C 侧 280 行、133 个通用 wrapper + 13 个专属包装，零 `#include`、零 `malloc`；已用 NDK clang 21
  `--target=aarch64-linux-android30 -O2 -Wall -Wextra` 编过（0 警告），TinyCC 兼容写法。

### 8) 字符串池位图分配器（`GENERATED:labpool`，默认开）

> 真机首测修掉两个 bug：CModule 数据段只读，`static volatile int pool_ready` 一赋值就 access violation
> （真机 2026-12-14），改用 JS 传进来的 `pool_stat[5]`；自检 Config 是独立 128 字节（C 读的是 `*pool_cfg`），
> 之前把字段写进了 8 字节的指针单元。修后设备实测 `pool_selftest=0`、状态 installed：
> allocs=200,950、frees=79,854、resizes=1、stale=0、rebuilds=1、used=328,970、failures=0、external 26,715 条。

`src/js/pool_fast.js`：基线在启动时用 CModule 接管了游戏的脚本字符串池（`0x259afc4`/`0x259b634`/`0x259ba18`），
但它的 `allocate()` 是**从 `cfg.next` 起对 `lengths[]` 的线性首次适配扫描**，每次 free 还把 `cfg.next` 拉回最小空洞。
上游在 64 bots 的服务器线程上采样到约一半时间花在这个 walk 上（Retroid，runtime）。

- 只换查找方式：加一张 524288 位的空闲位图（JS `Memory.alloc` 64 KB 传进 CModule），按 64 位字扫 + de Bruijn 取最低位，
  命中后用 `lengths[]` 复核（位图陈旧就修一位重试）。Config / 26 字节单元 / `external text` / counter / 失败回调与基线逐字段一致。
- 二次替换：基线已经 `replaceFast` 过三个入口，本块在它之上再换一次；alloc 走和基线 1981 行一样的入口 stub
  （`mov x2, x30` 取调用者返回地址，`string_caller` 靠它识别脚本字符串）。换失败就把已换的 revert 回去、记一次 `unavailable`。
- 线程安全：位图只在 `cfg.mutex` 里改；安装后**第一次真实调用在锁内重建**（不在安装现场裸扫正在被分配的 `lengths[]`）。
- 自检：安装前在独立 mmap 的 23.5 MB 测试数组上跑 `pool_selftest`（含 external text 的 4 条断言），跑完立即 munmap；
  非 0 就不安装。同一份 C 文本已用 NDK clang 编 wasm32 在 Node 里真跑过：selftest=0、external 块真的分配了。
- 状态：`globalThis.labPoolFast.stats()`（allocs/frees/resizes/stale/rebuilds/used/failures/externalCount）；
  开关 `labGpu.json` 的 `"pool":"0"`。

### 9) 线程优化：开关状态不再「关了重启又亮」+ 分级调度（2026-12-14）

真机证据（runtime）：`File.rename` 在 Frida 的 `File` 对象上根本不存在，基线写 `config.json`（线程开关）
和改名都调它，于是抛 `TypeError: not a function`（Beta3 日志里有 `config-write-error`）。结果是设置页把
线程开关写进 `local-settings.json`，`config.json` 的 `sched` 却停在上一次成功写入的值；重启后 UI 按
`config.sched` 显示，用户看到的「已关闭」又变回「开启」。

- `src/js/threads.js`（`GENERATED:labthr`，锚点 `JS_ANCHOR_BOOT`）在脚本顶层补 POSIX `rename` shim
  （`libc.rename`，成功 0 / 失败 -1），基线写盘路径不再静默失败；
- 线程真源改为 `local-settings.settings.gfx.thread`（没有该键才退回 `config.sched`）。启动时把它同步回
  `config.sched`，旧存档里已经分叉的值按用户最后一次选择修正；
- 设置提交后按 **写基线 config → 写 local settings → 启停线程优化** 的顺序在定时器里落地，
  冷启动路径不拿磁盘上的旧值覆盖当前运行态；`lab_boot.lua` 的 UI 同样以本地 `gfx.thread` 为准。

调度策略（同一块内）：

| 线程 | nice | 说明 |
|---|---|---|
| `WZM_Main` / `RenderThread` | -15 | 权限不足逐级退回 -10 |
| `Present` / `Backend` | -12 | 同上 |
| `WorkerN` / `PSO WorkerN` / `Thread-N` | -10 | 同上 |

只提优先级、从不降低；非游戏线程（如 `Chrome_IOThread`）一律不碰。自适应亲和性只对两个帧线程生效，
且必须同时满足：连续 2 个 2 s 采样里该线程在 little 簇、负载 ≥25%，并且**所有**性能核都在最低频率附近。
正常工作的 EAS 调度器不会触发；性能核在忙也不触发。关掉开关时，只恢复本块自己改过的 nice 与亲和性
（`Cpus_allowed_list` 前后对比），并核对线程 `starttime` 防止 TID 复用写错线程。

证据等级：`setpriority`/`sched_setaffinity`/`sysconf(_SC_CLK_TCK=6，Android NDK bits/sysconf.h)`、
`/proc/self/task/<tid>/stat` 字段（nice=19、utime/stime=14/15、starttime=22、processor=39）与 cpufreq sysfs
都是 static；**「阈值能改善调度」是 hypothesis**，只有真机 A/B 才能升格，因此整个块可关。
离线验证：`tests/js/threads_test.js` 34 项（假 Frida + 假 /proc + 假 cpufreq）覆盖开关启停、
重启恢复、-15 被拒回退 -10、性能核忙不绑核、关闭恢复原状；`tests/js/settings_runtime_test.js` 59 项。

### 10) 配装存储：主文件缺失/损坏时从备份原子恢复（`GENERATED:labeqfix`，2026-12-14）

基线 `commit()` 是 `write tmp → move(file, file.bak) → move(tmp, file)`。若在两次 rename 之间被杀
（掉电、OOM、闪退），主文件不存在；而基线的 `readFile()` 对「读不到」和「JSON 坏了」都只 `return false`，
只有抛异常（未知版本）才会去试 `.bak`。于是下一次启动是空存档，再保存一次就把旧配装覆盖掉。

`src/js/equipment_fix.js` 挂在 `JS_ANCHOR_BOOT`（基线 equipment store 初始化之前）补这一段：主文件
缺失或结构不受支持、而 `.bak` 是**基线真能加载的格式**（`wzm-310-equipment-v2` + `groups` 对象，或
`wzm-1797-equipment-v1` + `records` 数组）时，用 `tmp + rename` 原子恢复主文件。未知版本、结构不对的
JSON 一律不认，避免把垃圾备份盖到主文件上。不改基线加载器、不新增存档格式。
离线验证：`tests/js/equipment_fix_test.js` 12 项（正常/损坏/缺失/V1/未知版本/双坏/全新安装）。

### 11) Beta3 闪退日志审计（`reverse/findings/beta3-crash-audit.md`）

`reverse/crashes/logs/6.0.0-beta3/` 8 个文件、50 次 boot、41 条表面 `prev-crash` 记录，按时间与内嵌
crash info 去重后是 22 次：ART/boot.oat/框架 13 次、`libgame.so+0x25f67a0` 5 次、
`libwebviewchromium.so` 调用方 abort/breakpoint 3 次、系统 WebView dex 1 次。

- 50 次 boot 全部记录 `equipment-store-ready`，40 条 `equipment-saved`，**没有配装读写错误**；
  Beta3 包本身已含配装 v2 与 `$v` 父子节点修复。因此这些崩溃**不能归因于配装**，第 10 条是
  「另外发现的一个真实存档丢失窗口」，不是这 22 次崩溃的修复。
- 5 次 `libgame+0x25f67a0`（Worker0/Worker1）日志里只有 PC 与栈，没有致命错误串或 tombstone；
  其中 2 次关联 `waiting-ui-libraries:FrontEndScene`。要定位需要对应机型的 `logcat -b crash` 或
  `/data/tombstones`，现在不能写结论。
- 这些是 WZM 导出日志的摘要，不是完整 tombstone；把「栈在 libart/boot.oat」推断成某个具体 Java CHECK
  属于 hypothesis，文档里已按此标注。

### 12) 热路径三处修复（2026-12-14，脚本审查后）

仓库自己的规则（`fps_cap.js:54`：hook 只在 JS 定时器线程装，泵的 NativeCallback 里装容易卡死）
此前只被线程优化遵守。这一轮把同类问题按证据逐条修掉：

1. **键鼠开关不再在引擎线程装 hook**（`settings_runtime.js`）：`kbmSync` 原先在 `settings-save`
   那一拍同步调 `labKbm.boot()`/`stop()`，也就是在泵里 new CModule + 挂/摘 9 个原生 hook。
   现在泵里只同步纯内存的 `applySettings`，boot/stop 排进 `setTimeout(0)`；挂 hook 会暂停其它
   线程，放在引擎线程上轻则卡一下、重则死锁。测试同时断言「排队时 kbmBoots/kbmStops 仍为 0」。
2. **转制图 Umbra 不再每 500 ms 全表扫 dvar**（`oldmap_install.js`）：`if(!un)` 分不清「没扫过」
   和「扫过但没有这个 dvar」，后者会让引擎线程每 500 ms 重扫 `0x36fc` 个桶、建 2 万项 Map，直到
   离开对局。改成 `null=未扫 / false=确认没有`，并在离开该局（live≠2）和恢复后复位，下一局重扫。
3. **进场脚本先确认注册表就绪再追桶链**（`br_infil.js`）：`ensureNodes` 原来先 `refresh()`（读桶头
   和 next 指针）再 `ready(b)` 判闸，顺序反了；现在先 `base()` + `ready()`，再 refresh。

三处都只改控制顺序/缓存，不新增格式、不改偏移；`python tools/check.py` PASS（170 项）。
真机收益（尤其第 1 条的点按卡顿消失）仍需安装后 A/B，届时看 `wzm-thr` / `wzm-oldmap` / 键鼠日志。

### 13) 结构与稳定性整备（2026-12-15）

这一轮不改玩法，只动代码结构和失败可见性。产物经过逐字节比对：拆结构前后 harness 完全相同。

- **C 源码搬出 JS**：6 段内嵌在 JS 字符串里的 CModule C 代码（br_director 808 行、oldmap 330+81 行、
  pool_fast 263、gpu_batch 151、kbm 161）落到 `src/native/cmodule/*.c`，JS 里只留
  `/*__C_INCLUDE__:x.c__*/` 标记，`clean_base` 构建期按登记的引号/插值模式内联。JS 体积：
  `br_director.js` 1250→343 行、`oldmap_install.js` 959→520、`gpu_batch.js` 427→235、`pool_fast.js` 477→176。
- **启动脚本拆成 7 段**：`src/lua/boot_{gate,local,equip,page,match,lobby,pump}.lua`，构建时按
  `BOOT_PARTS` 顺序拼回**同一个 chunk**（不加分隔符、不改字节）；`tools/dev.py` 热更推拼接结果。
- **泵的失败可见性**：桥注入的 traceback 只认 `xxx.lua:行`，而我们是 loadstring 的 chunk，永远匹配不到，
  日志里只剩 `attempt to call a nil value`。现在 pump 自己取行号（`ERR:消息 @行<行<行`）；
  `lab.persistence.drain` 这个唯一未保护的字段调用改成显式类型检查 + 上报。
- **删死代码**：`lab_page` 的 `lobbySummary`/`M.summary`、`M.buildDownload` 菜单壳（页签版保留）、
  `part_lan` 两个无人读的 `_G` 别名、从未进包的 `src/js/oldmap_clamp.js`。
- **文案统一**（用户指定）：佛丹斯科 / 货船 / 军备竞赛 / 亡者之袭 / 夺旗 / 控制 / 战神 / 顶级 /
  大逃杀 / 环境光质量 / 表面反射 / 雷达显示常开；26 处旧写法全部统一。
- 注释：`dNNN：` 变更史标记从源码移除（规则进 `AGENTS.md` §6b）。

**Beta4 闪退取证**（16 份日志 / 10 机型）：去重 64 起 —— `boot-framework.oat`/`boot.oat` 35 起、
`libc.so` 10、`libart.so` 10、`libgame.so` 7、`libllvm-qgl.so` 2。55% 在系统 ART/oat，需 tombstone 才能定位；
`libgame` 那 7 起同样缺 tombstone，不能归因。76 次 `pump-lost` 全是 `__labPump` 全局消失（引擎重建 UI VM），
桥按设计重推引导体；121 次 `boot-retry-lost` 同理。本轮把「泵内部真错」与「VM 丢失」分开记录。

门禁：`python tools/check.py` → **RESULT PASS**（190 项单测；harness 894,063 B，sha256 前缀 `48d1b173d98121b8`）。

### 14) 泵框架化：core 层 + 队列 + 一次性安装（2026-12-15）

`boot_*.lua` 里 13 个 `do local unused=(function() … end)() end` 一次性块（合计 1513 行 / 约 54% 的引导体）
原本在**每次 VM 重推**时全部重跑。现在收口到新增的 `src/lua/boot_core.lua`（BOOT_PARTS 第一位）：

- `Lab.once(key, fn)`：安装器显式注册、同一 VM 幂等；12 个 IIFE 改成 `Lab.once('名字', function() … end)`，
  块体逐字未改（`tests/python/test_boot_split.py` 机器核对）；
- `Lab.queue`：泵里 8 个 `if lab.pendingX then … return` 换成 `pullOutbox()` + FIFO，11 个协议分支一个没少；
- `Lab.tick`：开局状态机、matchTick 变成按名字登记的 tick 任务；
- `Lab.fn` / `Lab.log` / `Lab.cache`：原生函数查找缓存、单一日志出口、settings 脏标记（本轮只接线，未替换所有调用点）。

效果（`tests/js/pump_behaviour_test.js` 实测）：`labPump` 函数体 **170 行 / 最大缩进 7 级 → 22 行 / 2 级**；
`boot_pump.lua` 497 → 485 行；单次泵的 Lua 分配计数 2.49 → 2.49（不增不减，因为 settings JSON 本来就有脏标记）；
分配真正下降的是引导期重推：全场景 129 → 125。

行为校验：假引擎（LUI / MenuBuilder / Dvar / MP_COMMON / 菜单树 / 假 File）跑「引导重推 A/B/C → 大厅 →
开始 → 开局 → 回大厅 → boot2/boot3」，返回字符串序列与改造前快照 `tests/data/pump_trace_before.txt` 逐字一致，
12 个协议前缀全部覆盖，无 `ERR:`/`ui:`。

**刻意的语义变化**：安装器现在「每 VM 一次」而不是「每次重推一次」。`equip-store` 的 `restoreAll` 因此不再
在每次重推时把 1371 个叶子重写一遍——这正是代码里原本注释承诺的行为，但真机上要确认「回大厅后配装不回滚」。

门禁：`python tools/check.py` → **RESULT PASS**（200 项单测；harness 902,949 B，sha256 前缀 `d957fc28014c93a0`）。

### 15) 热路径第二轮：一拍一次栈顶 / 合并短路 / 闭包出循环（2026-12-15）

审计给的是「每 600 ms 重复做的那几件事」，这一轮逐条清掉，每处要么有离线度量、要么有行为测试。

| 改动 | 改之前（每拍） | 改之后 |
|---|---|---|
| `Lab.top()` / `Lab.frame()`：一拍只问一次栈顶 | `GetFlowManager`+`GetStackTop` ×2（LobbyTick + 绑定） | ×1 |
| `mergeMapPacks` 签名短路（found 表身份 + 已装计数） | 3~4 张新表（含一张 9 元常量表） | 输入不变时 0 张 |
| 泵内闭包提到 chunk 级 | `findById`/`rec`/`openCfg`/`defer`/`openTab`/`pageMod` 每拍重建 | 0 |
| PC 风格：`tabNavigator` 走树 + 4 个闭包 + deps 表 | 每拍一次 | 每张菜单一次 |
| StoreButton 每 20 拍的整树重走 | 约 600 次 pcall（≈50 次/s） | 每 20 拍 1 次 `getParent()` |
| 画质签名 | `tostring`×9 + 9 元表 + `table.concat` | 9 个字段比较（值不变时零分配） |
| 原生函数查找 `n(t,h)` / `api(t,h)` / gfx dvar | `pairs` 全表 + 每个键 `tostring` | `Lab.fn` 缓存（命中时一次 `rawget` 复核） |
| `Lab.once.runAll` | 每拍遍历 12 个登记项 | 全部装完直接返回 |

JS 侧（对局内、与引擎抢 CPU 的部分）：

- `threads.js`：扫描周期 2 s → 5 s；已定住的后台线程每 4 次扫描（约 20 s）才复查
  `/proc/self/task/*/stat`，其余拍只记账；`perfIdle()`（读 4~8 个 `scaling_cur_freq`）改成
  「真要限制某个帧线程时才计算」。自适应限制仍要求连续两个采样都忙，只是从 4 s 变 10 s 下结论。
- `br_director.js`：`line()` 里的 17 键封顶表提到模块常量（原来每来一条事件重建一张）。
- `br_infil.js`：`libgame.so` 基址缓存（`pump()` 每拍走 `base()`，`findModuleByName` 每次遍历模块表）。

实测（`tests/js/pump_behaviour_test.js`，假引擎同场景）：单次泵的 Lua 分配计数 **2.49 → 0.41**
（全场景 129 → 40，单拍峰值 14 → 8）；返回字符串序列与 `tests/data/pump_trace_before.txt` 逐字一致
（43 行），24 项断言通过，12 个协议前缀全覆盖。

**经典地图清单的语义**（`mergeMapPacks`）：已装集合只增不减——安装器重扫期间 `found` 可能是空表，
旧实现会当场把两张图变回「未安装」。现在输入不变时连表都不重建；新增 `tests/python/test_map_packs.py`
（5 项）锁住「空 → 并集 → 不重复追加 → 输入不变不重建 → 缩表不回退」。VM 重建后 Lua 侧没有记忆，
真源是 JS 的 `globalThis.ProjectWZMOldMapsFound`：`labOmInstall.tick(L)` 在 `__labOmBridge` 标记缺失时
（= 刚换 VM）下一拍就重推，所以窗口 ≤ 2 拍；这段时间玩家还没法打开地图页。

**没有动的一处**：StoreButton 的 20 拍复查本来是整树重走（约 600 次 pcall / 12 s，约 1 ms）。
改成存活检查，但不做「绑定一次永不复查」——菜单子树被引擎重建时没有存活检查就再也恢复不了
（设置按钮变哑），这个风险换不来那 1 ms。

**死代码**：`part_match.lua` 里的模式网格（`partMatchModes` 13 条 + `partMatchModesUnsupported` +
`partMkModeCard` + `partModesGrid` + `partBuildMatchTabs` + 6 行导出）整块删除，378 → 221 行。
页面取的模式列表本来就只有 `boot_page.lua` 的 `ProjectWZMMPModes` 一个真源，这里那份是第二份、
从没被渲染过。新增 `tests/python/test_mp_modes.py`（3 项）钉住 13 个 ref 的顺序与中文名，
并禁止本文件再长出第二份模式表。

**收敛（同一轮）**：页面模块只剩一个加载器（`Lab.pageModule`；boot_page 的 `labPageModule` 改成薄包装，
只多要一条 `.build`）；`native()` 的 4 份拷贝收敛成 boot_local 顶部那一份，`PlayerData.IO` 的哈希查找也走
`Lab.fn`（命中后 `rawget` 复核，原生槽被替换时自动失效）；诊断通道统一走 `Lab.log`
（`click:` / `sel:` / `gfx:` 三处手拼字符串消失，输出格式逐字未变）。

**回归修复（`local-stats-reset`，真机验证）**：`Lab.once` 的约定是「返回非 `waiting*` 即装完」。这个块在围栏
还没就绪时返回 `"No local reset requested"`，迁到 once 之后被缓存成完成，围栏再也不会被请求，引导停在
`waiting-local-stats` —— 而 `boot_local` 的顶层 `return` 会把后面四段（page/match/lobby/pump）整段跳过，
所以 `__labTick` 的空页面自救也没机会注册，真机表现就是大厅空页面。改成返回 `waiting-local-reset`
（和 `local-autofire` 的 `Waiting for control profile API` 同一套约定），并把「块体里所有『还没好』分支
必须返回 waiting*」写进 `boot_core` 的硬约束注释；`onceCall` 在「之前 pending、这次装好」的路径上也补上
计数回收。修复后热更 44 s 到 boot-ok（`dev=True`，`r=hud:w=false;out`）。

**回归修复（设置按钮 `StoreButton`，真机验证）**：把 `findById` 提到 chunk 级时，递归里把 `getNextSibling` 的结果
写进了 `c`（随后 `c=nx`，`nx` 永远是 nil）—— 循环只沿第一个子节点往下找，`StoreButton` 在第 2 个兄弟位，
于是 `labHookTick` 的绑定整段静默失效：按钮文字停在引擎给的原字样、点了没反应。
同时 `__labSbLabel` 从来没被赋过值，20 拍复查改成 `getParent()` 存活检查后又会提前 `return`，文字不再被每拍写回
（旧版靠 20 拍重走树才碰巧改回来）。两处都修：`nx` 写回正确的槽；绑定 `Label` 时把引用缓存进 `_G.__labSbLabel`，
稳态每拍只对同一个对象 `setText`，不再重走树。`tests/data/pump_engine.lua` 的假大厅补了一个排在第 2 个兄弟位的
`StoreButton`（带 Label），`pump_behaviour_test.js` 新增两条断言（绑上 `button_action` + 文字=选项），
这类「只走第一个孩子」的错以后会被测试直接抓到。真机复核：`__labSbBound` 有值、Label 文字 `选项`、
调 `ProjectWZMLabOpenCfg()` 后栈顶变成 `labcfgmenu`。

**回归修复（开始按钮变灰，真机验证）**：`local-stats-reset` 迁到 `Lab.once` 后，围栏已经 PASSING 时它仍返回
`waiting-local-reset`，于是永远 pending；引导完成后它仍每拍被 `runAll()` 重试，一旦引擎把统计源切回 ONLINE
（开一次设置页 / 回大厅就会），块里的 `error("Offline source required")` 会把整条泵打断 ——
`ProjectWZMMatchTick` 再也跑不到，`state.button` 绑不上，开始按钮就停在引擎默认的灰色。三处一起修：
(1) 围栏已 PASSING 时该块返回成功（目标已达成），不再永久 pending；
(2) `labTick` 每拍读一次统计源，变了就 `ProjectWZMSetLocalMode()` 重新钉回离线（原来只在引导体执行时钉）；
(3) `labPump` 把 `Lab.once.runAll()` 挪到 tick/待办之后：安装点抛错仍以 `ERR:` 露出，但不会再饿死
开局状态机和待办出口。真机复核：开/关一次设置页后 `pendingN=0`、统计源=OFFLINE、
`ProjectWZMMatchStart.button` 已绑、泵不再返回 `ERR:`。

门禁：**RESULT PASS**（208 项单测，本轮新增 8 项；harness 901,644 B，sha256 前缀 `c1fc8ea8ab826ab9`）。

## v6.0.0-Beta3（2026-12-13 22:22）· 出包 + 收尾清理

harness **754,401 B** sha256 `a7486da6c38da6a6…`，对外包 **2,158,052,071 B**，`pack.py` 自检 PASS
（从成品 .apks 里把 harness 读回来逐字节对比）。

### 本版内容（相对 Beta2）

- 设置页 8 页签 + 自定义界面缩放 50%~150%（`ui_scale_pct` 持久化）；
- 局内 UI VM 重建：`boot-ok:in-match` 不再清 `labInMatch`，局内最小泵切 HUD（`hud:w=1;id=MPHUD`）；
- 战区撤离点 `noapache` dvar 注册为 0（失败只记一次，不 fatal）；
- 键鼠停用（parked）：设置页与框架保留、默认不 attach，理由见 `docs/KBM-PORT.md` §9；
- 导演事件日志不再逐帧写 `/sdcard`（封顶事件计数 + 30 s 汇总）；
- 新增 `tools/perf.py` 帧时间尺子（present 时序 → p50/p95/jank/fps，12 条口径单测）；
- 门禁 105 项 Python 单测（+12）。

### 收尾清理（本轮）

- `src/lua/lab_boot.lua`：删掉 `ProjectWZMDevErr` —— 上一轮定位时留下的全局，全仓没有读者；
  页面 loadstring / 执行失败的原因改走 `__labLastErr`（泵会带进 state.json 的 `r`，出包后 adb 直接读），
  信息没丢，只是从死通道搬到活通道。
- 仓库 `work/tmp` 上一轮已清 30 MB 探针文件；本轮新增的临时分析脚本（反汇编、对照脚本）用完即删。
- `dist/MANIFEST.md` 重新生成（15 个包，最新版指向 Beta3）。

### 验证

- `python tools/check.py` → `RESULT PASS`（105 项 Python 单测）
- `python tools/pack.py v6.0.0-Beta3 --release` → 自检 PASS
  （harness 754,401 B `a7486da6…`；页面 176,057 字符 `3bd8e7c1…`；引导体 116,708 字符 `f8368574…`）
- `unpacked/harness/current.js` 与包内 harness 字节数与 sha256 一致

### 已知问题 / 没做

- 无人机这一种连杀仍原生中止（SIGABRT，栈在 libart / boot.oat），其余连杀正常；
- 键鼠等上游给可用实现（`labKbmForce=true` 一条命令即可恢复安装路径）；
- 本轮**没有装机**：设备上还是旧的 arm split，要装用 `python tools/dev.py install` 或 `lab.py install`。
## 2026-12-13 · 性能审计（对照 reverse/优化性能.md）：导演事件日志不再写 FUSE

### 为什么

`reverse/优化性能.md` 的 P0/P1 里，离线能安全落地的部分前几轮基本都做完了（原生 pump 门控、
字符串池 arm64 stub、`0x40789c0` 走 CModule、渲染倍率/AA/阴影/AO 都是设置项），pipeline cache 也已确认
在用（`files/shadercache/pipeline_cache.psob` 129 MB，今天还在改写）。逐条对照见
`docs/PERF-AUDIT-2026-12-13.md`。真正还挂在热路径上的问题只剩一处：**主线程上的同步 FUSE 写**。

`br_director.tick()`（约 200 ms 一拍）里 `line(v)` 按事件 kind 封顶后返回 `null`，但原来照样
`log({msg:null})` —— 每拍最多 40 次 `JSON.stringify` + `/sdcard` open/write/close。一局战区几千次，
全部发生在主线程。

### 改动

- `src/js/br_director.js`：`tick()` 只对 `line()` 返回非空的事件写日志；被封掉的计入 `M.capHidden`，
  每 30 s 汇总一行（`br events: N suppressed by the per-kind cap`）；返回值加 `shown` / `hidden`。
  事件队列、封顶规则、导演逻辑一行没动。
- `tools/perf.py`（新增）：帧时间尺子。`present [秒]` 读 SurfaceFlinger 的 present 时间戳算
  p50/p95/p99/jank/big jank/fps（不改游戏、不挂 hook）；`swappy [秒]` 捞 logcat 里的 Swappy
  CPU/GPU 帧时间；`list` 找 layer；`selftest` 不需要设备。只统计真正上屏的帧（INT64_MAX 丢弃）。
- `tests/python/test_perf.py`（新增 12 条）：把口径钉死 —— pending 帧丢弃、最近秩百分位、
  jank 阈值 1.5x/2.5x、刷新周期缺省取中位数、Swappy 两种日志写法。
- `docs/PERF-AUDIT-2026-12-13.md`：md 逐条对照（现状 / 证据 / 本轮是否动）、热路径钩子清单
  （哪些是 C、哪些还是 JS、为什么留着）、下一步需要的四项真机 A/B、以及「不要做」清单。

### 边界

没有新增 hook、没有改任何偏移、没有碰基线（`unpacked/harness/baseline.js` 一处未动）；
`0x4070928` 的每 bot JS 监听器和 `0x43f6ed4` 的每帧 JS 监听器仍在基线里，要动必须走
`src/harness/patches.json` 的 REVIEWED 流程，本轮不动（收益要先有帧时间数据）。

### 验证

- `node --check src/js/br_director.js` 通过
- `python tools/perf.py selftest` → `{"ok": true, "checks": 5}`
- `python tools/check.py` → `RESULT PASS`（105 项 Python 单测，比上一轮 +12）
- 设备侧行为不变，只少写日志；下次进战区应能看到 30 s 一条的 suppressed 汇总
## 2026-12-13 · 键鼠停止推进：labkbm 转 parked，清掉调试探针

### 为什么

上游 otherwzm build 202612131240 的 `[kbm]` 段（C 源码 + 7 个 hook）在本机是**不驱动**的：设备实测
（OnePlus 9、明确启用、整局 80 s）对局里 `keyboard+mouse playing` 已经打出来（`km.on=1`、键鼠事件
都到了钩子），但 `0x2afc904` 的 `onLeave` 一次没执行 —— 引擎的控制器 poll `0x25f41c0` 在我们的机器上
没有走，合并进 `img+0xd7ec740` 的值没人读。上游那份能用的样本是有实体手柄的机器，poll 本来每帧都在跑。
静态复核（capstone）确认偏移与字段全部对得上，所以不是移植错，是这条路本身依赖「手柄存在」。
结论：**等上游更新**，不在这上面继续堆补丁。

### 改动

- `src/js/kbm.js`：停用。`boot()` 在 `keyboard_mouse=1` 之后直接返回 `{ok:false,why:'parked'}`（不 attach、
  不分配 CModule）；只有 `globalThis.labKbmForce===true` 才走原来的 `install()`（代码一行没删，上游更新后
  一个开关恢复）。文件头写清停用原因与证据；顺手删掉上一轮排查用的 `pad-hit` / `pad-read` 探针（那是
  调试垃圾，`attach(A.pad, ...)` 回到 `{onLeave:cm.kbm_pad_leave}` 一行）。
- `src/js/settings_runtime.js`：`kbmSync` 把 `'parked'` 当成正常状态记一条 `wzm-gfx {kbm:'parked'}`，
  不再记成 `boot-failed`（它不是失败、也不重试）。
- `tests/js/kbm_test.js`：新增 parked 三条（不 attach / 状态可读 / 与 `disabled-in-settings` 区分），
  原来测 install 的用例显式置 `labKbmForce`。
- `docs/KBM-PORT.md`：§0 改成停用结论，新增 §9（设备现象、poll 的逐条反汇编、四个调用点、判读），
  §7 的重复条目与 §8.4 的验证步骤同步。

### 边界

设置页「键鼠 / 键位」两页、21 个 `kbm_*` 数值键位、`labKbm.applySettings/status/stop` 全部保留；
`kbm.c` 原文、8 条 ABI 偏移、CModule 包装一行没动；不开 `labKbmForce` 时设备上不产生任何 hook。

### 验证

- `node tests/js/kbm_test.js` -> `OK 86 checks`
- `python tools/check.py` -> `RESULT PASS`
- 设备侧（下次进游戏）：启用键鼠只出现一条 `wzm-gfx {kbm:'parked'}`，没有 `wzm-kbm armed`，
  `labKbm.status().hooks === 0`。
+## 2026-12-13 · 设置页「键鼠 / 键位」两页 + settings-save 接线

### 为什么

labkbm 块（GENERATED:labkbm，默认关）已经有 boot/applySettings 接口，但玩家没有任何入口去开它、
调灵敏度、改键位；设置文件里的 keyboard_mouse / kbm_* 也没人消费。本轮把这两层接上，
仍然默认关闭，不改变未开启时的对局行为。

### 改动

- `src/lua/part_settings.lua`：`STG_TABS` 在「高级」之后加「键鼠 / 键位」（共 8 个）。键鼠页 4 项
  （启用键鼠 / 鼠标灵敏度 / 瞄准倍率 / 反转 Y 轴），灵敏度与倍率用自绘「－ 数值 ＋」行（0.1 步进）；
  键位页 21 个动作，两列 × 11 行、行高 56px，点一行在 14 个候选键之间循环，只写 `gfx['kbm_'..action]`
  数值键码（None=-1）+ pendingSettings。`kbm_*` 的 21 个 `key = '…'` 注释行给桥的 GFX 白名单用。
- `src/js/kbm.js`：新增 `KEY`（14 个候选键的 keycode <-> 键名；鼠标用私有码 900/901），
  `keyName/keyCode`；`applySettings` 读取 `kbm_<action>` 数值键位，`none` 表示解绑；显式 `s.keybinds` 仍整表覆盖。
- `src/js/settings_runtime.js`：`applyGfx()` 末尾调 `kbmSync(gfx)` —— settings-save 的 gfx 交给
  `labKbm.applySettings`，`keyboard_mouse=1` 且未启动才 `boot`，0 时 `stop`；失败只 log 一次，不影响画质。
- `tests/python/test_settings_kbm.py`（7 条）、`tests/js/kbm_test.js`（83 条，新增键码/数值键位）、
  `tests/js/settings_runtime_test.js`（53 条，新增 labKbm 接线场景）。
- `docs/KBM-PORT.md` §8：页签几何、键位映射表、数据流、设备验证步骤。

### 边界

不做按键捕获（跨 VM 通道）；键位持久化只走 gfx 数值 + local-settings.json，不新增文件读取。
C 源码 / 偏移 / hook 逻辑一个字未动。

### 验证

- `python tools/check.py` → RESULT PASS（93 项 Python 单测 + node 行为测试）。
- 设备侧未验证（本轮不碰设备）：设置页外观、CModule 能否编译、键鼠是否真的驱动角色，
  步骤见 `docs/KBM-PORT.md` §8.4。

## 2026-12-13 · 键鼠块（labkbm）落地，默认关闭

### 为什么

老外 2026-12-13 的 build 202612131240 有了对局内键盘 + 鼠标（`[kbm]` 段 + `kbm.c`）。本轮把其中**离线能证实的**
部分移植成本项目的一个 GENERATED 块：键位表、`keybinds` 解析、键位到手柄按钮/摇杆的映射、鼠标 1:1 视角，
输入只来自 GameActivity 的 JNI 原生入口（真 Android 事件）。

### 改动

- `src/js/kbm.js`：新增块（含 `kbm.c` 原文内嵌）。装载只定义 `globalThis.labKbm`，不 attach、不读盘、不起定时器；
  只有 `labKbm.boot()`（`globalThis.labKbmOn===true` 或设置键 `keyboard_mouse`）才进 `install()`。
  CModule 不可用/编译失败/缺符号三种情况都返回明确原因并回滚已挂的 hook，不降级、不留半截。
- `tools/clean_base.py`：`JS_KBM` + `splice_js()` 拼 `labkbm`（锚点 `JS_ANCHOR_SETTINGS`）+ `allowed` 集合登记。
- `abi/3.10-cn.json`：8 条新偏移（4 个 GameActivity 原生入口 + 4 个游戏内挂点），每条带首字 `sig`。
  证据：`.rodata` 0xeb7e8 起的 JNINativeMethod 表、`0x20e2924` 的加密视角写法、`0x2afc904` 的字段搬运，
  全部在 `ref/libs/libgame.so`（sha256 1f2ec35c…）上逐条核对过。
- `tests/js/kbm_test.js`（71 条）、`tests/python/test_kbm.py`（15 条，含内嵌 C 与上游 `bundle.kbm` 逐字节比对）。
- `docs/KBM-PORT.md`：依赖盘点、证据等级、缺口与设备验证步骤。

### 边界

菜单鼠标当手指、指针隐藏、按键提示文字、键位捕获 UI 都没有进默认路径；`km.prompt` 恒 0，
所以 `kbm.c` 里未验证的 `0x1cb9630`/`0x5f81018` 提示重解析永远不会被执行。默认路径与 Beta3 第三轮一致。

### 验证

- `python tools/check.py` → RESULT PASS。
- 设备侧未验证（本轮不碰设备）：CModule 能否编译、合并是否真的驱动角色、鼠标相对轴是否可用，
  步骤与判读见 `docs/KBM-PORT.md` §6。

## 2026-12-13 · Beta3 第三轮：局内丢库不再卡死、设置恢复修正

### 闪退链（src/lua/lab_boot.lua）

真机日志：`match-start` 后 +9 s `pump-lost`，随后一直 `waiting-ui-libraries:FrontEndScene`，
引擎最终受控退出。FrontEndScene 是前台专用库，局内 UI VM 重建时不存在，旧逻辑永远等不到。
现在用 `CONDITIONS.InGame()` 证明在局内时不再等前台库，也不重跑整段大厅引导（那段会加载
前台菜单），只装一个最小泵让桥不再判丢。

### 局内 HUD

最小泵里恢复 HUD 一项：按 `ProjectWZMSavedSettings.gfx.i_hud_style` 判断是否要主机版，
包装 `HudManager.CreateHud`（建 HUD 那一下把 `IsTouchEnabled` 当 false），当前是触摸 HUD 时重建一次。
日志会写 `hud:w=1;id=<当前 HUD>`。

### 设置恢复（平滑/线程）

存档文件确认无误：`smooth:0`、`thread:0` 都已写入；但运行时 `ProjectWZMGyroSmooth` 是 nil，
因为旧代码只在大厅画质重放里写它，而重放早于设置加载且被永久 one-shot 挡住。现在：
- `applySettings` 无条件从存档写 `ProjectWZMGyroSmooth` / `ProjectWZMLabThreadSetting`；
- 画质重放改成按值签名判断，设置晚加载也会重新应用；菜单重建清签名而不是清永久标志。

### 验证

- `python tools/check.py` → RESULT PASS（harness 706,172 B，71 项单测）。
- 已安装到设备；连杀退出、HUD、设置重启保持仍需一局复测。
## 2026-12-13 · Beta3 第二轮：战区人机、设置页整合、启动页侧栏、HUD 与闪退取证

### 战区人机落地后不动（src/js/br_director.js）

运行时日志给出直接原因：`br-director init:false why:"offset-mismatch"`。基线在开机/起图时用 Frida
Interceptor 改写了 `0x40789c0`、`0x4070928` 的入口指令，而导演守卫拿文件里的原始首字去比对，必然不符，
于是导演从未 attach，人机仍由基线的“网格投放”摆到地面、没有寻路目标。守卫改为：这两条不再比字节，
`per_client_frame` 核对基线的挂接状态（`lab310FixedSquads.hook/cfg`），`bot_think` 明确跳过（本模块不开
drops）。其余 11 条仍逐字节校验，失败明细会写进 `br-director` 日志。

### 局内 HUD（src/lua/lab_boot.lua）

- 设为“手游版”时不再每局 `CloseHud()+CreateHud()` 重建触摸 HUD（旧版 want=false 也会重建一次）。
- “有菜单压着”的判定从 `top.menu` 改成 `top.name`，与老外一致：局内 HUD 自己在栈上但没有名字时不再挡住重建。
- 增加一次性状态诊断（`hud:w=…;g=…;hm=…;id=…;m=…;c=…`），由泵写入现有日志，供真机定位。

### 设置页（src/lua/part_settings.lua / lab_page.lua / tools/clean_base.py）

- “界面”页签并入“显示”，页签变为 显示/图像/细节/高级/改名/关于。
- 恢复“自定义界面缩放”：50%~150%、5% 步进，保留原六档快捷值；平板可自行调校自绘 UI。
- 桥的 GFX 白名单把 `uiScale` 钉在 0.5~1，100% 以上会被丢弃：新增白名单整数键 `ui_scale_pct` 作为
  持久化真源，`pageScale` 优先读它并放宽到 0.5~1.5，旧存档仍回落到 `uiScale`。

### 本地对局页高级子页（src/lua/lab_page.lua）

前四项（分数/时长/倒计时/复活无敌）点了没反应的根因：规则按钮写 `lab.matchRules` 后，`commit()` 又用
页面快照 `st` 把它们覆盖回去。改为以 `lab.matchRules` 为唯一真源，`commit()` 把 `mr` 同步回 `st`；
其余规则项不再被冲掉。

### 启动页（src/web/index.html）

- 顶栏“选项”改为 Warzone 方形键（直角、金色双描边、48px 触控高度）。
- 选项弹窗保持 Material 3 观感，改为左侧导航栏 + 右侧内容：每项横排“图标+文字”，选中项圆角药丸高亮。
- 窄屏（≤560px）概览行改为上下排列并允许换行，不再被省略号裁掉。

### 连杀奖励闪退取证（只读，未改代码）

- 设备 exit-info 与 logcat -b crash 显示不是原生崩溃（无本包 tombstone、无 reason=2 SIGNALED）。
- 崩溃会话时间线：match-start 后 +9.1s `pump-lost` → `waiting-ui-libraries:FrontEndScene` 不再恢复 →
  约 6 分钟后引擎自身 `finishAndRemoveTask + exit(0)`；局内 tick/HUD 均未运行，因此“Lua 越界访问已销毁 UI”
  与“pool 溢出”在本次不成立。
- 5 次同族 fatal exit 中 3 次紧跟第三人称相机 hook（0.41~0.60s），相关但未证明因果；需关第三人称 A/B。
- 结论：连杀奖励不是已证根因，UI VM 丢库才是共同前置；本轮只修了 HUD 白重建这个确定问题。

### 验证

- `python tools/check.py` → RESULT PASS（含 Lua 契约、ABI 53 项、71 项单测）。
- `python tools/check_page.py` → PASS；启动页在 360×800 / 800×360 / 1280×720 截图复核。
- 设备行为（战区人机是否移动、HUD 是否切到 MW2、连杀是否仍退出）仍需真机一局确认。
## 2026-12-13 · 设置与运行时集成（v6.0.0-Beta3 候选）

- 启动页改为 Material 风格选项弹窗，关于内容放入弹窗子页，支持键盘焦点返回。
- 高级设置复用统一存储；12 个注册表画质键交给 `labgfx`，游戏渲染预设/阴影/FOV 统一调用页面模块入口。
- 原生设置原值快照使用持久化哨兵；恢复后页面模块重载不会再取回旧快照。
- 经典地图安装状态以目标 Lua VM marker 确认；UI VM 重建或地址复用时补推安装桥。
- 配装 JSON 树把标量父节点转换为子树时保留原值到 `$v`，包括 0、false 和空字符串。
- UI 库严格等待条件不变；缺项诊断增加 `waiting-ui-libraries:<name>`。
- 战区只实现进场场景 Dvar。佛丹斯科/重生岛镜头尚待 3.10 CN 设备验证；当前没有独立出场/撤离接口，exfil/outro 未实现。
- 连杀奖励闪退未证明由配装树导致，未宣称修复；HUD 未验证路径未改。

验证：`python tools/check.py`（RESULT PASS，71 项 Python 测试）、`python -m unittest discover -s tests/python -p "test_*.py"`、`node tests/js/settings_runtime_test.js`（45 checks）、`python tools/check_page.py`。

## 2026-12-13 · 目录重排 + 门禁收敛 + 文档纠错（v6.0.0-Beta2 之后，没有出包）

### 结构

- 按生命周期分层：`dist/`（成品）、`unpacked/`（解包）、`reverse/`（逆向成果）、
  `work/`（只剩可再生的 `tmp/`）、`tools/bin/`（第三方二进制）、`ref/thirdparty/`（别人的包）。
  旧→新对照表见 `docs/STRUCTURE.md` §4；决定与代价见 `docs/decisions/0002-v6-layout.md`。
- 路径收进 `tools/paths.py`：`clean_base / repack_harness / lab / dev / crash` 五个脚本改从这里取，
  以后搬目录只改一个文件。
- 模板线（`build.py` / `validate.py` / `src/agent/lab_startup.template.js` / `tests/js/check_generated.js`）
  归档到 `archive/build-line/`，并写明「它不进发布包」。从此只有一条出包路径。
- 新增 `tools/check.py`（一条命令跑完全部门禁）与 `tools/pack.py`
  （校验 → 重签 arm → 组装容器 → 回读产物核对 harness），`tools/inventory.py` 负责占用盘点与
  `dist/MANIFEST.md`。**为什么**：出包要走三步手工命令、且没有任何一步会核对
  「产物里的 harness 是不是刚构建的那份」。

### 测试（这两个本来就是红的，不是新引入）

- `tests/python/test_clean_base.py`：夹具 `BASE` 少了 `globalThis.lab310CreateMatch();}` 锚点，
  18 项里 16 项报错；补锚点、把 `labbrdir` 加进默认期望、新增 `brd=False` 与锚点缺失两个用例。
- `tests/lua/test_contract.py`：以前扫的是**不进包**的模板线，于是 `ProjectWZMOldMapState`
  被误报「只读未写」；改为扫 `src/lua` + `src/js` + 基线 harness 的写入方（这才是运行时真正写它的人）。

### 清理（约 6.4 GB，全部是重复或可重建）

逐字节确认后才删：`work/tmp/asset-base.apk`（1.70 GB，与 `unpacked/splits/asset.apk` 相同）、
`work/tmp/d79`（2.06 GB 旧摊包）、`archive/tmp-archive/install`（2.06 GB 旧摊包）、
`bots/v91`、`map38/lib`（两个 libgame 副本）、`archive/tmp-archive/br`、`__pycache__`。
一次性探针与截图搬到 `archive/workbench/`（结论已在 `reverse/findings/`）。

### 文档纠错（原描述错在哪）

| 文档 | 原来写的 | 实际 |
|---|---|---|
| `AGENTS.md` §3/§4 | 出包走 `build.py dNN`、改 hook 去 `src/agent/lab_startup.template.js` | 出包走 `clean_base` + `pack.py`；hook 写 `src/js/*.js`；模板线不进包 |
| `README.md` | 目录树含 `release/`、`work/splits`；校验只有 `validate.py` | 同 §1；校验是 `tools/check.py` |
| `最新版.md` | 最新版 d164、`work/out/d164.apks` | v6.0.0-Beta2、`dist/release/v6.0.0-Beta2/`（旧文件归档为 `archive/docs/最新版-d164-旧.md`） |
| `docs/testing.md` | 门禁 `build.py` + `validate.py` | `check.py`（含 split 缓存一致性） |
| `docs/PITFALLS.md` | #7/#8/#17 引用 `build.py`/`validate.py`/`check_generated.js` | 改成 `clean_base`/`pack.py`/`check.py`；§ 标记改回反引号 |
| `docs/architecture.md` §3 | 模块职责指向模板线 | 指向 `src/js` 块 + 基线 harness |
| `CHANGELOG` | 末尾多一个重复的 `# CHANGELOG` 头 | 已删 |

### 验证（都实际跑过，不是「应该没问题」）

- `python tools/check.py` → **RESULT PASS**；harness 658,757 B sha256 `5f3f9eac…`，
  与迁移前**逐字节相同**（迁移只动路径，不动产物）。
- `python tools/pack.py --splits-only` 连跑两次 → `arm.apk` 字节相同（`BC54E790…`）。
- `python tools/pack.py smoke --out work/tmp/packtest.apks` → 2,157,947,011 B；
  5 个 split 的 CRC 与已发布的 `v6.0.0-Beta2` **完全一致**（容器整包 sha 只因文件 mtime 不同而不同，
  所以 `pack.py` 记录并对比条目 CRC）。测试产物已删。
- 19 项 Python 单测通过；Lua 契约、ABI 偏移、split 缓存一致性 PASS。

## v6.0.0-Beta2（2026-12-12 23:03）· 内容清点

harness 658,757 B sha256 `5f3f9eac…`，对外包 2,157,947,011 B。相对 Beta1 的实际改动：
战区内容并进「基本」页；设置新增「高级」子页（导出日志/陀螺仪采样率/平滑/线程优化，都是真写入）；
图像页恢复并生效渲染倍率；改名页与启动页打通；启动页去掉「跳过」、改自动推进并修
「正在连接更新服务器」的放行时机；经典地图装上后不再回退成「未安装」；顶栏按钮高度对齐。
逐条理由见 `VERSION.md` §1 与 `reverse/findings/`。

## 2026-12-12 收尾：两张经典地图装好了，问题全在「推送」这一环

### 结果（runtime，设备上看到的）

- `files/zone/` 里两套文件都在：`mp_mgl_luxury.ff` 152 MB + `srv_*`/`*.xpak`/`*.xsub` + 语言包；货场同款。
- `labOmInstall.state()` 两张都是 `installed:true`；`ProjectWZMOldMapsFound = ["mp_mgl_shipment_iw9","mp_mgl_luxury"]`。
- 大厅右下角地图选择已经能选到「货场 5v5 | 团队死斗」，说明清单已经进到 `ProjectWZMMPMaps`。

### 三处真 bug（都是这一轮新写的代码里抓出来的）

1. **`src/agent/lab_startup.template.js` 的自由代码不进产物**：clean_base 只拼 `GENERATED:*` 块，
   我把 `labVmEval` 和 tick 钩子写进模板正文，白跑一轮（设备上 `typeof labVmEval === 'undefined'`）。
   已搬进 `labominstall` 段（它拼在泵函数体里，`L` / `getTop` / `getField` / `pushString` / `call` / `loader` 都在作用域里）。
2. **`labVmEval` 必须两步**：`lua_pcall(1)` 只是调 `loadstring(src)` 把 chunk 留在栈顶，
   再 `lua_pcall(0)` 才执行。只做第一步静默无效（不报错、不生效，最难查）。
3. **页面 `refresh` 漏了 `local st`**：替换那段时把 `local st = type(info) == 'table' and info or {}` 删掉了，
   `st[r.ref]` 立刻抛错，而调用方是 `pcall(refreshDl)` —— 错误被吞，行状态永远停在初始文案。
   补回后下载页立刻显示：佛丹斯克「已安装」、酒店/货场按安装器状态显示。

### 现在的状态

- 下载页多了一行状态：`安装器：<phase> <pct>%　已装 N 张`（推送/进度的现场证据，也给玩家看）。
- 局域网主机：`_G.ProjectWZMLanHost/Stop` + 「开启主机/停止主机」按钮（老外 `Lobby.SetupSystemLinkDvars` →
  `xstartprivateparty` → `xstartlobby`）。**这一步只能在设备上点一次确认**，本轮没点到。
- 战区导演：`labbrdir` 块已进产物（652 KB harness），默认开，`globalThis.labBrDirOff()` 关；
  `init` 失败只 log + 自动关闭，网格投放 hook 不动。**第一次 BR 对局才会真正初始化**（懒加载），
  看日志 `br-director` 的 `init:true` 与 `director on, grid placement off`。


## 地图安装：按老外 OMI 原文重做；装完的图终于会进多人列表

### 设备上的真因（runtime）

1. 下载是通的，但**页面没有任何进度**：`state()` 从 `phase:"recipe" bytes:162730` 涨到 2,527,165，
   然后进入 `phase:"build"`，step 一路从 1 涨到 5,544（5544 步 / 392 MB）。页面只写「安装中…」，
   看起来就是卡死 —— 「一直装不好」的直接观感来源。
2. **装完也不会变「已安装」**：`lab.mapPacks` 只认 `_G.ProjectWZMOldMapsFound`，而这份清单只存在于
   JS（`globalThis.ProjectWZMOldMapsFound`），桥从来没把它推回 UI Lua。于是装完的图不进多人列表，
   页面也一直显示「未安装」。
3. **索引从来没下载过**：旧代码只在 3 个目录里找 `oldmaps.json`，找不到就报 `oldmaps.json not found`；
   老外的 `omIndex` 是从发布仓库拉这份清单的。
4. 连接被掐住时没有超时：C 侧只有 `CURLOPT_TIMEOUT=600`，配 3 次重试 = 最长 30 分钟没有任何输出。

### 改动（static，逐字对齐老外 `wzm_android.js:2817-2940`）

1. `src/js/oldmap_install.js` 第四段整段换成 OMI：`omRefs/omInstalled/omFree/omIndex/omC/omRun/
   omProgress/omInstall` 同名、同顺序、同失败路径。只做三处适配：`bundle.omc` → 内联 `OMC`；
   `on('oldmapinst')` → 泵的 `labominstall:<ref>` 触发；`UPD_BASE` → `labOmUrls()`。
2. `labOmUrls()`：gh-proxy 镜像优先、直连兜底；`media/labmirror.txt` 写 0/1/2 换首选（默认 0 = gh-proxy.com）。
3. `omFetch()`：一条 `G` 行按顺序重发（老外只发一条，镜像一挂就整单失败）。
4. `OMC` 只在 `step_get` / `step_range` 各加两行 `CURLOPT_LOW_SPEED_LIMIT/_TIME`（1 B/s、60 s），
   其余与 `work/tmp/foreign_new/omc.txt` 逐字节相同 —— 这是「连着但一个字节也不来」的唯一出口。
5. `omRun` 加 10 分钟「一步都没动」看门狗：把卡死变成可见的失败，不重试、不吞错。
6. 模板新增 `labVmEval(L, src)`：JS→UI Lua 的唯一通道（labLan 与安装器共用）；泵尾部
   `labOmInstall.tick(L)` 每 500 ms 推 `_G.ProjectWZMOldMapState`（ref/phase/pct/err）与
   `_G.ProjectWZMOldMapsFound`（已装清单）。
7. 页面下载行：`安装中 N%` / `安装失败：<err>` / `已安装（重进游戏生效）`。
8. 索引下载失败但本地有旧清单时用旧的（老外那里直接报错，页面就再也点不动了）。

### 局域网：补上「主机」这一步（static，老外 `gfx.txt:921-936`）

老外的主机不是自研协议，就是引擎自己的 SystemLink 大厅服务器：
`Lobby.SetupSystemLinkDvars(0)` → `xstartprivateparty` → `xstartlobby`。
我们之前只有前两段（`ProjectWZMSystemLinkReady`），所以别的设备永远搜不到 —— 缺的正是 `xstartlobby`。

- `lab_boot.lua`：新增 `_G.ProjectWZMLanHost()` / `_G.ProjectWZMLanStop()`，逐条照老外；
  停止主机**不发** `xstopprivateparty`（老外 2026-12-05 的结论：它会把主机自己的 party 一起停掉）。
- `part_lan.lua`：主机栏加「开启主机 / 停止主机」按钮 + 状态行；开图仍走大厅 PLAY，不另造起图路径。
