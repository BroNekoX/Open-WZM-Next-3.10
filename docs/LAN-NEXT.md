# 局域网联机：现状与下一步（2026-12-18）

> 配套：本轮逐条变更见 [CHANGELOG](../CHANGELOG.md) 的 `v6.8-dev` 段；更早的静态调查见
> [reverse/findings/lan-660-20261217.md](../reverse/findings/lan-660-20261217.md) 与
> [lan-663-20261217.md](../reverse/findings/lan-663-20261217.md)。
> 状态：**v6.7 发布后的开发线，未出对外包**。最后一次实机（6058fbe3，2026-12-17 夜）
> 用户已成功加入别人的 v6.7 房间并进到对局；后续「重载大厅 / 配装 / 过局保房」是否都消失，
> 还需要下一轮双机验收。

## 1. 现在能走到哪

已跑通：开主机（xstartprivateparty → xstartlobby）→ 另一台被搜到 → 加入 → 进入对局。
本轮补上了这条链上四个断点（实现细节/证据等级见 CHANGELOG）：

| 断点 | 现场 | 本轮处理 | 证据强度 |
|---|---|---|---|
| 停止主机后再加别人房失败 | 弹“无法连接到主机”，party 还 n=1 | join 前 `inParty/sameParty/leave` 清旧 party | 修后已实测能进局 |
| 加入后一直重载大厅 | guest 菜单每帧重建 / 停在登录 fence | `lanGuardTick` 清 MainMenuMobile fence + partyUI dirty | 老外源码 static，待独立复测 |
| 有人卡在“选择配装” | guest 的 online 档案是空的 | `gueststats` 写 0xbacf760 的 +0x180/+0x184 | 已看到 `stats source: offline profile kept`，待界面复测 |
| 过一局房间都没了 | guest 在结算页先调 stop=true leave 退掉双方 party | guest 等 host：拦 leave，20 s 兜底 | 老外源码 static，**未过局复测** |

另有常驻检测：JS `lan-probe`（vm/hostWanted/status/servers/sidekeep sets/kicks，500 ms 变化才记）、
Lua `lan-party`（页面刷新时成员/队伍）、`lan-start`（guest 被拦/ host 开房）。这些只读，不改行为。
**注意**：本轮最后一次加入期间 `lan-party` 一条都没出现（页面没刷新），说明“页面型日志”不适合当主证据；
下一轮要在 boot pump 里独立记 roster（见 §4）。

## 2. 下一轮最该先修的：guest 队全是 team 0

实机（2026-12-17 22:xx，n=4，房主在房内时）：

- host：team=2；三个真人 guest：**team=0**（而且并不是同一队）；host team2 里只有 1 个 bot（friendly=1 的
  “波黎扎”），team1 里是 3 个 bot。进对局后三真人还是 team=0，只有 host 和 1 个 bot 在 team2。
- `sideKeep` 的 C 帧钩子/JS tick 只写 **slot 0**（host）；老外的 Android 侧 `party_requestTeam`
  本来就到不了 console —— 等于老外也没解决这一格，不能照抄。
- 候选修法（static 结构，改后必须看 runtime）：
  1. host 的大厅、开局前（`state.phase=='create'` 之前）用 `0x1246bf0(party, slot, want)` 给
     **每个 xuid>2^32 的真人 slot** 写同一个 `want`（= `lab.side` 1/2）。host 的 slot 0 已有。
  2. 不要拿 DataSource 的 `memberIndex` 当 native slot：日志 host idx0 / guest idx1,2,3 而 kick 的
     “slot” 是另一套（slot1..17）。用 `party+slot*0x240+0x22f8` 的 xuid，或已有的 `0x119561c(party,xuid)`。
     先验证 team 的 per-slot 偏移是 `slot*0x240+0x22e0`（slot0 的 0x22e0 已读通），不匹配就只读不写。
  3. 只在大厅/开局前写，别在局内每帧写；在 host 的 `create` 阶段不够时可在帧钩子里写到 host 收到
     “开始”之前。验收看 `alwaysLoaded.activeParty.members.i.team` 全为 2（或 1）并且进局能正常复活。
  4. “全员同队”是跟老外 `sideTeamWant`（host 偏好全队同 side）一致的最小方案。若以后要做 2v2，再引入
     每个 guest 的 side 请求和 host 队列；不要半套。

## 3. “房间信息画面”与 host 设置

现在的 guest 在点了加入之后 `lanState.status` 会固定为“正在加入对局 …”；
`lanPlayers()` 能显示成员，但“房间信息”区（`lab_page.lua` 的 LAN 页）读的是**本机**地图/模式/人机，
不是 host 的。建议分两层做：

1. **先补状态与提示（低风险）**：由 party 状态派生 `room = {role='guest'|'host', n, hostName}`。
   若 `n>1`：状态文字变“已加入 <房名> 的房间，等房主开始”，自动留在房间信息区；显示成员、
   每人 team（战队标签）、房主名字。别等 `lanState.status` 自己变。guest 的“开始游戏”继续被
   `boot_match` 的 guest 检查拦住并显示“等待房主”。
2. **再搬 host settings（老外做法）**：otherwzm js:1148-1258。
   - host：在 `0x24491cc(NET_OutOfBandPrint)` 的 `inforesponse\n` 文本尾加 `\wzm\<payload>`（长度 <1000）。
   - guest：`0x14c6e50`（inforesponse handler）读 x0 的 info 字符串，取 `\wzm\` 后的 payload，
     放进 JS 的 `lobby_infos`（按 hostname/xuid+age 去重，8 s 内有效）。
   - guest 每约 2 s 做一次安静查询（`lan.clear(-1,1); lan.reset(); lan.search(params 26016/10)`），
     别真去 join。payload 必须清洗（去控制字符/反斜杠/竖线），不信任网络文本。
   - 我们的 LAN 页显示 host 的 map/mode/friendly/enemy/difficulty/side，标记“由房主设置”；不要写回本地
     `lab.selectedMap`，回自己的单人房设置仍在。第 2 层没做之前别在某处假装读到了 host 设置。

## 4. 过局、角色记忆、离开

已装的 guest wait 见 CHANGELOG §4，下一轮先验收，而不是再加新逻辑：

- 两个真人、host 开一局：guest 在结算页点“返回大厅”时应看到 `lan-leave guest waits for host after match`，
  不出现离开房间；host 回大厅（stop=false）后 guest 也要回大厅且 party 仍在（n=4）。
- 若 20 s 仍没回：看 `host did not end match in 20s; original leave`，这是兜底。若记录没出现，
  说明 `matchOver` 的 DataSource 路径/时机不对，先用 pcall 的读取结果做日志再改。
- **lobby_leave 还没做**：guest 想自己离开时需要一个按钮/命令，老外 js:1182-1192：
  `0x118ee8c(party,0)` 造 ref → `0x2893508(err,&0,0x17)` → `0x1246174(party,ref,0,err)`；
  之后要 xstartprivateparty 给自己回来。没有它，只能等 host/超时。
- **lobby_mem / 角色记忆**：UI VM 一换，Lua 的 `ProjectWZMLanHosting`/`lab.side` 等会掉；
  host 的 hostWanted 已有 JS 跨 VM 变量。下一轮把“上个大缸是 guest/host、成员 xuid 集合、host 名字、
  age”放 JS（像 `labLobbyMem`），进入新 VM 用它判断是“赛后回大厅”还是“真的 solo”，再决定是否清状态。
  没有它，断线后 DataSource 还会保留旧成员（老外叫 deadSig），会误判。
- 断连/被踢 dialog、maxplayers 自动踢（老外 2320-2332、6069-6115）、BR LAN（我们 `state.mode=='br'`
  还把 lanHost 强制 false）可排在这之后。

## 5. 可观测性：先让下一轮能判案

- `lan-party` 依赖页面刷新，本轮实测在加入过程中 **0 条**；改成在 boot pump 里每约 2 s 比较 mem
  snapshot（n / xuid 排序 / team by memberIndex / m.role / hosting / lanState.status / server count）
  并只在变化时 `Lab.log('lobby-roster',…)`。页面日志可以保留，但不能是唯一。
- `lan-probe` 的 `t` 现在是 `Date.now()` 纪元毫秒，其余日志用 session 内 `t`。下次统一用
  `Date.now()-labT0`，并加 `roster hash`（不直接把全部名字拼进去）和 `role`。
- 日志落盘：WZM-logs.txt 本轮只保留到 22:55 的旧 session 653877，session 514080/809236 只在
  `lab.py log` 的内存 ring 里看得到；应用死后无法重拉。验收后立即 `lab.py log` 打文本存
  `work/…` 或做日志导出；或者让 session 结束/安装前自动 export 一次。不要只信 `WZM-logs.txt`。
- 两条内存里看到的事实（供下一轮比对）：`t=76375 wzm-lobby stats source: offline profile kept (guest/host)`
  出现在 join 之后；随后 82 s 出现 `boot-ready boot-ok:in-match`（VM 地址变了，说明加入/进局会换 UI VM）。
  重新入房没有成功时，过 ~20 s 弹窗“无法连接到主机”前 `lan-probe` 的 status 一直是“正在加入对局 …”。

## 6. 建议顺序（每条以「双机实测 + 日志」收口）

1. **验收当前**：一个 host、一个 guest，**不要秒开**，确认 join 后菜单稳定（`boot-ready` 不每秒重复）、
   能进配装界面、能看房间信息、过局后房间仍在。缺哪条就先修哪条（别继续加功能）。
2. **guest 队伍**：host 给所有真人 slot 写 team（§2）→ 开局前后看 DataSource。
3. **role/room 状态 + lobby_mem + guest stats 32/30s**；`lobby_leave`。
4. **host setting 广播 / 真实房间信息**。
5. **断连 dialog、max players 自动踢、BR LAN**。
6. 再考虑互联网跨网（netc），那不是本轮缺口；不要用 LAN 列表的假广告冒充在线联机（见 LAN-HOST-PORT）。

硬约束：只在大厅或明确的过渡时刻写 party（不要热路径）；native slot 只按 xuid 取；所有新 offset 先写 ABI
与信号校验；新 Lua 代码加在 boot_gate 最小泵能跑到的位置（in-match 时 boot_pump 不会执行）。


## 2026-12-18 下午更新：自绘 LAN 房间层已实机（单机）

- 新增 `src/lua/part_lanroom.lua`（PAGE_PARTS 尾部）：`M.buildRoom(parent)` 生成整屏自绘房间层
  （房间信息、12 行 roster、配装 / 退出房间 / 开始游戏 / guest 等待）。`Lab.lanRoomTick` 在
  MainMenuMobile top 且 host / n>1 / `lab.lanRoomJoinAt` pending 时把它挂到 `top.menu`；
  phase 离开 idle、dismissed、掉线后摘除。`lab.lanRoomJoinAt` 由 join/joinip 的 sendLan 设 30s。
- 真机点击已验证：开始画面「开始游戏」→ 选择模式 → 局域网 → 开启主机 → 自动回 MainMenu 房间层；
  配装→原生 MobileCustomizationHub→返回仍在同一层；退出房间→ stop、回 MainMenu；
  开始游戏→ phase=startPending → 预载配装位 → 在局（港口，计分/倒计时在走）。
- 引擎坑：`RequestAddMenu('labroompage')` 在 timer/processEvent 里调用只改栈顶，屏幕仍显示旧
  MainMenu；这条 page-stack 方案已删。MainMenu 上的 UIElement overlay 的按钮其实能点（之前误判是
  1080p 中心锚点 y 坐标算错）。在 labmodeselect 的 build 末尾预建隐藏层也可点，现作为后备。
- **尚未验收**：第二台 guest 加入后的房间层/退出/配装；过一局后自动回房与 host 是否仍响应。
  本轮单机只走到入局（没有等 20 分钟一局完结），不能把「过局保留」当成交付结论。


## 2026-12-18 傍晚：房主门控收尾 + 统一 LAN 角色判定

- 房主被自绘房间层盖住是误伤：`lanRoomTick` 曾写 `eligible=host or n>1 or pending`。现在只有
  `roleName=='guest'` 或 `roleName=='solo' and pending` 才显示；`ProjectWZMLanHost` 成功与「开启主机」
  按钮成功都清 `lab.lanRoomJoinAt`。房主回 MainMenu，用「选择模式」正常选图/玩法/人机。
- 角色判定统一走 otherwzm gfx:2303-2315 的 lobbyRole：新增 chunk-local `lanRoomRole()`，
  `rawset(_G,'ProjectWZMLanRole',lanRoomRole)`，返回 `'host'|'guest'|'solo', n`。n>1 时只看 activeParty
  memberIndex=0 那行的 `isMyPlayer`（true=host，false=guest）；读不到（nil）才回退旧 flags，不能再把未知
  压成 false。`lanRoomTick`、`part_lanroom.refresh`、`boot_match.start`、create 的 lanHost、`lkGuest`、
  boot_pump 的 sidekeep 现在都是同一结论（修掉 gate 判 guest、房间页却显示“你是房主”的分叉）。
- guest 主动「退出房间」补上 otherwzm gfx:2384-2391 / 2485-2490 的 lobbyFixPriv：`lobby_leave` 后 1 秒
  `ProjectWZMLanRestartPartyAt` 把本机私人大厅起回来，避免主菜单挂旧成员表。
- 真机点验（统一 helper 之前、门控已改的同一轮）：开启主机 → MainMenu children=8、overlay=nil、
  hosting=true；再进选择模式 children=25 无 overlay；改地图硬地→油厂、改玩法团队死斗→占领都读回
  `lab.selectedMap/lab.mpMode`，再改回；完成回主菜单仍 hosting=true 且 `ProjectWZMMatchStart.button`
  绑定原生开始按钮。统一 helper 后没有继续设备测试（用户说测试由他做）。
- 仍只有单机到入局的证据，**没有**双机验收：guest 加入/房间页/退出/配装、过一局自动回房、host 过局仍应答、
  guest 队伍。host settings 广播、断线 dialog、lobby_mem、BR LAN 仍未做。
