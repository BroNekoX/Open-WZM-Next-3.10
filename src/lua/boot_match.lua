-- One generation counter invalidates timer callbacks that belong to an older start.
-- static: otherwzm 2026-12-28 defaultLua:888-898,1010-1018,1244-1250.  Their CANCEL
-- invalidates pending menu:Wait callbacks; without it a slow Verdansk load can receive
-- a second StartPrivateMatch after the 20 s fallback reset the button.
state.cancel=function()
 if state.phase=="idle" or state.started then return false end
 if state.loadingTick then Lab.queue.push('local-play','reset-idle') end
 state.gen=(state.gen or 0)+1
 state.phase="idle";state.sawGame=false;state.error=nil
 state.startedAt=nil;state.started=nil;state.button=nil
 return true
end

local function start(menu)
 if state.phase~="idle" then return true end
 -- 访客不能走本地 start：否则进 create 分支会把 host 的 party 重建掉。
 -- 不能只看 Lobby.AreWePrivatePartyHost()：本地单人房它也是 false（6.6.3 首版因此误拦没联网的玩家）。
 -- 只有“当前这个大厅有 >1 个真人，且本机不是 host”才是 guest；solo 一律放行原有 start 流程。
 local lanMembers=0
 pcall(function()
  local n=tonumber(Lobby.GetCurrentNumLobbyMembers(0)) or 0
  for i=0,math.min(n,18)-1 do
   local x=tonumber(LUI.DataSourceInGlobalModel.new('alwaysLoaded.activeParty.members.'..i..'.xuid'):GetValue(0)) or 0
   if x>4294967296 then lanMembers=lanMembers+1 end
  end
 end)
local guest=false
if lanMembers>1 then
  -- 统一走 boot_gate 的 roster 判定（memberIndex 0 + isMyPlayer），不再用会残留的
  -- ProjectWZMLanHosting / state.hosting；VM 重建或 join 后短暂窗口也不会弄反 host。
  guest=(lanRoomRole(true)=='guest')   -- 安全判定不能吃 lanRoomRole() 的秒级缓存
end
 if guest then
  if rawget(_G,'__labGuestBlockN')~=lanMembers then
   rawset(_G,'__labGuestBlockN',lanMembers)
   Lab.log('lan-start','guest-block|n='..lanMembers)
  end
  local hint=LUI.UIText.new()
  hint:SetAnchorsAndPosition(0.5,0.5,0,0,-560*_1080p,560*_1080p,105*_1080p,165*_1080p)
  hint:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File));hint:SetFontSize(30*_1080p);hint:SetAlignment(LUI.Alignment.Center)
  hint:setText("等待房主开始游戏；访客不能重新建房")
  menu:addElement(hint)
  menu:Wait(3000).onComplete=function()pcall(function() hint:RemoveFromParent() end)end
  return true
 end
 -- 停房后的 1 秒恢复私人大厅任务不能跨进下一局；加载早期 CONDITIONS.InGame 仍可能是 false。
 if rawget(_G,'ProjectWZMLanRestartPartyAt') then
  rawset(_G,'ProjectWZMLanRestartPartyAt',nil)
  Lab.log('lan-restart','cancelled by match start')
 end
 if ProjectWZMMatchMemoryReady==false then
  if not state.memoryWarning then
   local hint=LUI.UIText.new()
   hint:SetAnchorsAndPosition(0.5,0.5,0,0,-560*_1080p,560*_1080p,105*_1080p,165*_1080p)
   hint:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File));hint:SetFontSize(32*_1080p);hint:SetAlignment(LUI.Alignment.Center)
   hint:setText("RESTART LAB BEFORE STARTING A MATCH")
   menu:addElement(hint)
   state.memoryWarning=hint
   menu:Wait(4500).onComplete=function()state.memoryWarning=nil;hint:RemoveFromParent()end
  end
  return true
 end
 local selection=ProjectWZMLocalCustomization
 if selection.squadSize~=2 and selection.squadSize~=3 and selection.squadSize~=4 then return false end
 local picked=selection.selectedMap
 state.pickedMap=picked
 state.map=picked
 state.zombie=(selection.brZombie==true and picked=='mp_mgl_escape4')
 state.locale=nil
 state.squadSize=selection.squadSize
 state.teamSize=selection.teamSize or 6
 state.mode="br"
 for _,m in ipairs(ProjectWZMMPMaps or {})do if m.ref==state.map then state.mode=selection.mpMode or "war" end end
 local modeOk=rawget(_G,'ProjectWZMModeOK')
 if state.mode~='br' and type(modeOk)=='function' and not modeOk(state.map,state.mode) then
  state.mode='war' selection.mpMode='war'
 end
 local valid=state.mode=="br" and (state.map=="mp_mgl_escape4" or state.map=="mp_mgl_verdansk")
 for _,m in ipairs(ProjectWZMMPModes or {})do if m.ref==state.mode then valid=true end end
 if not valid then return false end
 -- Converted maps may run under another engine ref (Nuketown -> Hardhat, locale 201). Start and native layers use the real ref.
 if state.mode~='br' then
  local resolve=rawget(_G,'ProjectWZMRealMap')
  if type(resolve)=='function' then
   local ok,r,loc=pcall(resolve,picked)
   if ok and type(r)=='string' then state.map=r;state.locale=loc end
  end
  if picked=='mp_mgl_nuketown' then state.map='mp_mgl_hardhat';state.locale=201 end
 end
 -- 「随机」阵营：每次主机起局重抽（2=特别小组 / 1=战术核心），并发布给 sidekeep/BotAssign。
 if selection.sideRandom then
  math.randomseed(os.time() + math.floor((os.clock() % 1) * 1000000))
  selection.side = (math.random(1, 2) == 1) and 1 or 2
  rawset(_G, 'ProjectWZMHostTeam', selection.side)
 end
 -- 难度量表按老外（defaultLua:736-738 / 877 / 905-906、gfx:1931）：BR 难度 0..4
 -- （0 RECRUIT / 1 REGULAR / 2 HARDENED / 3 VETERAN / 4 ELITE），**写给引擎的一律 min(d,3)**。
 -- Lobby 的机器人难度只认 0..3；4=ELITE 是原生导演（brd_set_diff）另加的一层，不是引擎档位。
 -- 旧版把页面 0..3 放大成 0/2/4/6 直接写 Lobby，等于喂了 4 和 6 两个越界值。
  -- 页面接口不变（仍是 0..3）。MP 与 BR 的难度来源必须分开：part_br.lua 一打开页面
  -- 就把 lab.brDifficulty 设成 0，旧的 state.difficulty=state.brDifficulty 会让多人
  -- 永远拿 0=新兵，把多人页面选的 botDifficulty 整个吞掉。
  state.brDifficulty=tonumber(selection.brDifficulty) or tonumber(selection.botDifficulty) or 4
  if state.brDifficulty<0 then state.brDifficulty=0 elseif state.brDifficulty>4 then state.brDifficulty=4 end
  if state.mode=="br" then
   state.difficulty=state.brDifficulty
  else
   state.difficulty=tonumber(selection.botDifficulty) or 0
   if state.difficulty<0 then state.difficulty=0 elseif state.difficulty>3 then state.difficulty=3 end
  end
 -- BotAssign 包装（boot_pump apply）读的是这个全局；必须在任何 start/arming 的设定调用前写入，
 -- 否则第一次生效的是上一局难度（6.6.2 的 difficulty 串线）。
 rawset(_G,'ProjectWZMMatchDifficulty',state.difficulty)
 state.thirdPerson=selection.thirdPerson
 -- 4.5：多人对局的总人数 = 自己 + 我方人机 + 敌方人机。
 -- 旧版写的是 teamSize*2（固定 12），这个 dvar 是「主机实际人数上限」，
 -- 引擎会照着它把人机补满 —— 于是不管滑杆怎么调，进游戏永远是 6v6。
 -- 先读 lab（local-settings.json 恢复的就是它），再退回页面全局，最后按 teamSize。
 -- 只读全局的话：重启后用户没进过选择页，全局还是 nil，滑杆值就丢了。
 local ff=tonumber(selection.friendlyBots) or tonumber(rawget(_G,'ProjectWZMFriendlyBots'))
 local ee=tonumber(selection.enemyBots) or tonumber(rawget(_G,'ProjectWZMEnemyBots'))
 if not ff then ff=(tonumber(selection.teamSize) or 6)-1 end
 if not ee then ee=(tonumber(selection.teamSize) or 6) end
 if ff<0 then ff=0 elseif ff>15 then ff=15 end
 if ee<0 then ee=0 elseif ee>15 then ee=15 end
 state.botFriendly,state.botEnemy=ff,ee
 if state.mode=="br" then
  -- 老外 defaultLua:799：大厅人数按整队向上取整。我们先只把「总人数夹到本图大厅上限」
  -- 这一半落地（佛丹斯科 48 -> 32 就是 DEV ERROR 5225 那条的修复）；整队取整的值
  -- 记在 state.brLobby 里，等 C 侧 lab310FixedSquads 的人数白名单（模板 2235 行的
  -- 16/24/32/48/64/120）放宽后再拿去当 playerCount —— 那个 dvar 是「主机实际人数上限」，
  -- 引擎会照它把人机补满，写一个不在白名单里的数（例如 50）会同时关掉投放。
  local lobby=(rawget(_G,'ProjectWZMBRLobby') or {})[state.map]
  local total=tonumber(selection.selectedBRCount()) or lobby or 32
  if lobby and total>lobby then total=lobby end
  if total<2 then total=2 end
  state.brLobby=math.ceil(total/state.squadSize)*state.squadSize
  state.playerCount=total
 else
  state.playerCount=ff+ee+1
 end
  if state.map=="mp_mgl_verdansk" then
   local installed=false
   local seen={}
   local gate={'ready=0'}
   for _,pack in ipairs(n(CDNI,"54a1c71f3a918166")()) do if pack.type==4 and tostring(pack.map):find("43f09a1075a2731e",1,true)then seen[#seen+1]=tostring(pack.status)
    local tot=tonumber(pack.totalSize) or 0
    local got=tonumber(pack.downloadedSize) or 0
    local ptype=tonumber(pack.type) or 0
    local pstatus=tonumber(pack.status) or -1
    local index=tonumber(pack.index) or -1
    -- status 3/4 is not an installed pack. Only 5 means ready; accepting 3/4 let the
    -- player into a start that the engine bounced back to the lobby.
    -- static/runtime: otherwzm 2026-12-28 defaultLua:1005-1008 uses status==5;
    -- 7.0.0-a1 WZM-logs (55).txt shows status==5 when tot==got.
    if pstatus==5 then installed=true end
    gate[#gate+1]='type='..ptype..',status='..pstatus..',tot='..tot..',got='..got..',index='..index end end
   gate[1]=installed and 'ready=1' or 'ready=0'
   -- verdansk-gate 的 JS 消费方（br_infil.js）把这个串解析成结构化日志；
   -- 字段即 gate 判定用的同一组值（static: 上面的判定就是照着它们算的）。
   rawset(_G,'ProjectWZMVerdanskLog',table.concat(gate,'|'))
  if not installed then
   rawset(_G,"ProjectWZMVerdanskStatus","status="..table.concat(seen,","))
   local hint=LUI.UIText.new()
   hint:SetAnchorsAndPosition(0.5,0.5,0,0,-560*_1080p,560*_1080p,105*_1080p,165*_1080p)
   hint:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File));hint:SetFontSize(30*_1080p)
   hint:SetAlignment(LUI.Alignment.Center)
   hint:setText("佛丹斯科资源未就绪 status="..table.concat(seen,","))
   menu:addElement(hint)
   menu:Wait(4500).onComplete=function() hint:RemoveFromParent() end
   return true
  end
 end
 state.phase="hosting"
 state.gen=(state.gen or 0)+1
 state.startedAt=os.time();state.started=nil;state.error=nil;state.sawGame=false
 -- BR 的人机走 FFA（assignBrBots），这里不再发 party_requestTeam ——
 -- 在佛丹斯科会把主机推进「请求换边」流程，表现就是卡在「正在等待主机」。
 if state.mode~="br" then
  local ba=rawget(_G,'ProjectWZMBotAssign')
  if type(ba)=='function' then ba(state.botFriendly,state.botEnemy) end
 end
 ProjectWZMSetLocalMode()
 selection.setMatchPerspective(selection.thirdPerson)
 state.phase="hosting"
 state.hostT=0
 return true
end
-- The match may reset renderer/profile dvars and gyro config without changing the saved gfx.
-- Drop the value-only replay cache and one-shot pump markers so the next lobby tick applies
-- the same choices again. Called only on match exit / failed-start timeout, never per tick.
local function clearGfxReplayMarks()
 for _,k in ipairs({'__labGfxSigT','__labTexQueued','__labRpQueued','__labHzQueued','__labGyroQueued'}) do rawset(_G,k,nil) end
end
-- BR start hand-off. Kept in the match module so the generation that scheduled the
-- 1.5 s menu wait is also the only one allowed to call StartPrivateMatch. The generic
-- tick in boot_pump still serves multiplayer. The callback records an exception and
-- returns to idle instead of leaving phase="loading" until some later timeout.
local function tickBrStart()
 if state.phase~='startPending' or state.mode~='br' then return nil end
 if (os.time()-(state.pendingAt or 0))<1 then return 'local-play:waiting-party' end
 rawset(_G,'ProjectWZMMatchDifficulty',state.difficulty)
 local assign=rawget(_G,'ProjectWZMBrAssign')
 if type(assign)=='function' then pcall(assign,state.playerCount) end
 state.phase='loading'
 state.botsFixed=nil
 local flow=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
 local top=flow and LUI.FlowManager.GetStackTop(flow)
 local menu=top and top.menu
 if not menu or type(menu.Wait)~='function' then
  state.gen=(state.gen or 0)+1
  state.phase='idle';state.started=nil;state.startedAt=nil;state.error='no-menu';state.lastStartError='no-menu'
  if type(Lab)=='table' and type(Lab.log)=='function' then pcall(Lab.log,'start-callback','no-menu') end
  return 'local-play:started:false:no-menu'
 end
 local gen=state.gen or 0
 menu:Wait(1500).onComplete=function()
  if (state.gen or 0)~=gen or state.phase~='loading' or state.started then return end
  state.started=true
  local ok,err=pcall(MP_COMMON.StartPrivateMatch,0)
  if not ok or err==false then
   state.gen=(state.gen or 0)+1
   state.phase='idle';state.started=nil;state.startedAt=nil;state.botsFixed=nil
   state.error=tostring(err);state.lastStartError=tostring(err)
   Lab.queue.push('local-play','started:false:br')
   Lab.log('start-callback',tostring(err))
  else
   Lab.queue.push('local-play','started:true:br')
  end
 end
 return 'local-play:match-start-queued'
end
Lab.tick.add('br-start',tickBrStart)

rawset(_G,"ProjectWZMMatchTick",function()
 -- 老外 defaultLua:768-774：局内探测必须放在最前面 —— 局内根本没有 MainMenuMobile 栈顶，
 -- 放到下面那句 return 之后就永远看不到「已经进过局」，赛后复位也就永远不会发生。
 -- 进过局又回到前厅 = 这一局结束（打完或中途退出）：状态机回 idle，
 -- 否则 start() 开头的 phase~="idle" 会让「开始游戏」再也点不动。
 local inGame=false
 pcall(function() inGame=CONDITIONS.InGame() and true or false end)
 if inGame and state.phase~="idle" then state.sawGame=true end
 if state.sawGame and not inGame and state.phase~="idle" then
  state.gen=(state.gen or 0)+1
  state.phase="idle";state.sawGame=false;state.button=nil;state.error=nil;state.startedAt=nil;state.started=nil
  clearGfxReplayMarks()
  return "local-play:ready-again"
 end
 local flow=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
 local top=LUI.FlowManager.GetStackTop(flow)
 if not top or not top.menu or top.name~="MainMenuMobile" then return end
 local menu=top.menu
 local layout=menu.MobileMainHubLayout
 local panel=layout and layout.MobilePlayPanel
 local button=panel and panel.MobilePlayButton
 -- 不要每拍 return 一个诊断串：Lab.tick.due() 遇到非 nil 就停，后面的 wzm-resource/队列/once 全被饿死。
 -- 菜单刷新后同一函数会继续跑，等 button 出现即可；需要排错看 state.phase。
 if not button then return nil end
 -- 连续对局：对局结束 / 起图失败退回大厅后，状态机必须回到 idle，
 -- 否则 start() 开头那句 phase~="idle" 会让「开始游戏」从此点不动。
 -- 阵营是随机分的：startPending 时读不到（host==nil）就先不管，起图后再读一次
 -- 真实阵营，把我方人数补到玩家真正所在的一边。
 if state.phase=="loading" and not state.botsFixed then
  state.botsFixed=true
  local plan=state.botPlan
  if state.mode~="br" and (not plan or plan.host==nil) then
   local ab=rawget(_G,'ProjectWZMBotAssign')
   if type(ab)=="function" then pcall(ab,state.botFriendly,state.botEnemy) end
  end
 end
 -- 兜底只针对尚未交给引擎的等待（hosting→arming 正常远小于 20 s）。
 -- StartPrivateMatch 之后的慢加载由 sawGame 判断；旧版在这里不检查 started，
 -- 佛丹斯科加载超过 20 s 会被误复位成 idle，按钮又能点，表现为无反应后弹回。
 if not state.sawGame and not state.started and state.phase~="idle" and state.startedAt and (os.time()-state.startedAt)>20 then
  state.gen=(state.gen or 0)+1
  state.phase="idle" state.button=nil state.startedAt=nil state.started=nil
  clearGfxReplayMarks()
  return "local-play:reset-idle"
 end
  if state.button~=button then
   local function onStartClick()
    local ok,res=pcall(start,menu)
    if not ok then
     state.lastStartError=tostring(res)
     local L=rawget(_G,'Lab')
     if type(L)=='table' and type(L.log)=='function' then pcall(L.log,'start-callback',tostring(res)) end
     return state.phase~="idle"
    end
    return res
   end
   button:registerEventHandler("button_action",onStartClick)
   button:registerEventHandler("button_action_disable",onStartClick)
   button:SetButtonDisabled(false)
  state.button=button
  return "local-play:bound"
 end
  if state.phase=="create" then
   -- 局域网主机已有访客时，不能走 local-create-match-lobby（那条会重建 party、把访客丢掉）。
   -- 老外 defaultLua:816-841：只数 64 位 xuid 的真人，沿用现有大厅直接起图。
   local lanMembers=0
   pcall(function()
    local n=tonumber(Lobby.GetCurrentNumLobbyMembers(0)) or 0
    for i=0,math.min(n,18)-1 do
     local x=tonumber(LUI.DataSourceInGlobalModel.new("alwaysLoaded.activeParty.members."..i..".xuid"):GetValue(0)) or 0
     if x>4294967296 then lanMembers=lanMembers+1 end
    end
   end)
   local lanHost=(lanRoomRole(true)=='host')   -- 安全判定 fresh
   -- BR 主机同样沿用现有 party 起局；只有 local-create-match-lobby 会重建 party 丢访客。
   -- This dvar supplies the host's actual player limit (default 16).
   -- 局域网多人房沿用老外的 12 人上限，否则 0 人机/少人机的房只允许 1 人，访客会被挤掉。
   if lanMembers>1 and lanHost and state.mode~='br' then state.playerCount=12 end
   n(Dvar,"2414681ecab880f")("#x3818c699a5caaee4f",state.playerCount)
   if lanMembers>1 and lanHost then
    if rawget(_G,'__labLanStartLogN')~=lanMembers then
     rawset(_G,'__labLanStartLogN',lanMembers)
     Lab.log('lan-start','lan-host|n='..lanMembers..'|mode='..tostring(state.mpMode))
    end
    state.phase="start"
    local tail=':mp:0:0'
    if state.mode=='br' then
     tail=':'..tostring(state.map)..':'..tostring(state.squadSize)..':'..tostring(state.brDifficulty or state.difficulty or 0)..':'..tostring(state.playerCount or 0)
    end
    return "local-play:lan-lobby-start:"..lanMembers..tail
   end
   state.phase="start"
   -- 第 6 段 = BR 难度（0..4，4 = ELITE）：战区导演 labbrdir 只认这一段（不喂 playerCount，
  -- 它不夹范围，48 会被当成难度 48 → 永久 ELITE）。模板只读 parts[1..4]，多一段不影响。
  local loc=state.locale and (":"..tostring(state.locale)) or ""
  return "local-create-match-lobby:"..state.map..":"..state.squadSize..":"..state.playerCount..":"..(state.thirdPerson and "1" or "0")..":"..tostring(state.brDifficulty or state.difficulty or 0)..loc
 elseif state.phase=="start" then
  state.phase="arming"
  state.armT=0
   n(Dvar,"2414681ecab880f")("#x33c4bfc3d1fd6467f",-1)
   n(MatchRules,"e859fda0484d3de")(state.mode)
   -- Enable the original legacy rules buffer before editing it. Without
   -- this call GetData and SetData silently return no results.
   n(MatchRules,"4ab57db91146f919")(1)
   MLG.SetUsingMLGRules(false)
   local set=n(MatchRules,"9550565068844cb")
   local get=n(MatchRules,"3a9f1f51625857f")
   if state.mode=="br" then
    -- 佛丹斯科的大厅配方不认这些 key（v4.1 一个都不写），写进去会把规则缓冲弄脏，
    -- 起图时引擎读规则失败 → DEV ERROR 72232。只有重生岛写。
    if state.map=='mp_mgl_escape4' then
    -- 配方支持的 key 随地图/模式不同。写不进去只记录，不阻断开局：
    -- 旧版在这里把 phase 置成 error 并 return，玩家看到的只是「点了没反应」。
    local missing=nil
    -- 只写配方真的定义过的 key。写不存在的 key 会把规则缓冲弄脏，
    -- 起图时引擎读规则失败直接退回大厅（就是那句「读取比赛规则错误」）。
    for _,opt in ipairs({{"teamSize",state.squadSize},{"squadSize",state.squadSize},
                          {"lastStand",1},{"lastStandHealth",100},{"lastStandTimer",60},
                          {"allowArmor",true},{"radarAlwaysOn",1}}) do
     local readable,cur=pcall(get,"commonOption",opt[1])
     if not readable or cur==nil then
      missing=(missing and (missing..',') or '')..opt[1]
     else
      pcall(set,"commonOption",opt[1],opt[2])
      local ok2,value=pcall(get,"commonOption",opt[1])
      if not ok2 or value~=opt[2] then missing=(missing and (missing..',') or '')..opt[1] end
     end
    end
    state.rulesMissing=missing
    end
   -- 3.6.2: restore loot table dvars (s2 removal left Rebirth with no guns/crates).
   -- item defs: horizontal on both maps; zones: resurgence_mgl ONLY on escape4,
   -- Verdansk keeps the engine default - that is the original mapping.
   local setLoot=n(Dvar,'e3cb005036e0c0f')
   setLoot('#x3e38e16d9fbf3fc43','mp/loot/br/horizontal/loot_item_defs.csv')
   -- 佛丹斯科原来只写物品表、不写区域表 → 有物品定义但没有刷取区域，
   -- 地上自然空荡。参考包按地图选目录：佛丹斯科 horizontal，重生岛 resurgence_mgl。
   if state.map=='mp_mgl_escape4' then
    setLoot('#x3add02e4fff48882f',state.zombie and 'mp/loot/br/zxp_mgl/loot_table_zones.csv' or 'mp/loot/br/resurgence_mgl/loot_table_zones.csv')
   elseif state.map=='mp_mgl_verdansk' then
    setLoot('#x3add02e4fff48882f','mp/loot/br/horizontal/loot_table_zones.csv')
   end
   -- 老外 defaultLua:739-741 / 870：BR 子模式写在字符串 dvar #x37611a2790a0bf7fe 上
   -- （'resurgence_mgl' = 队友存活时的复活倒计时 + 跳伞再部署、没有古拉格；'' = 经典古拉格）。
   -- 3.10 国服上这一项我们没有任何 runtime 证据（尤其「写空串」是否等于「不写」），
   -- 所以只在页面显式给了 lab.brResurgence（数字）时才写，默认一个字节都不动。
   local wasZombie=lab.zombieActive==true
   if state.zombie or wasZombie or lab.brResurgence~=nil then
    local r=tonumber(lab.brResurgence) or 1
    local v=state.zombie and 'zxp' or (r~=0 and ((rawget(_G,'ProjectWZMBRResurgence') or {})[state.map] or '') or '')
    setLoot('#x37611a2790a0bf7fe',v)
    state.subModeValue=v
   end
   lab.zombieActive=state.zombie==true
   if state.mode=='br' then Lab.queue.push('labzxp',state.zombie and '1' or '0') end
   local bb=rawget(_G,'ProjectWZMBrAssign')
   if type(bb)=='function' then bb(state.playerCount) end
   else
    local ba=rawget(_G,'ProjectWZMBotAssign')
    if type(ba)=='function' then ba(state.botFriendly,state.botEnemy) end
  end
   -- 局内规则：写入不校验（不同模式支持度不同），失败也不阻断开局。
   -- 佛丹斯科（BR）一个规则 key 都不写。它的配方不认这些 key，写进去只会把规则
   -- 缓冲弄脏，起图时引擎读规则失败 —— 就是「读取比赛规则错误」/ DEV ERROR。v4.1 本来
   -- 也是一处都不写。MP 与重生岛照旧。
   if state.mode~="br" or state.map=="mp_mgl_escape4" then
    local mr=lab.matchRules or {}
    -- 只有当前配方真的定义了这项才写。写不存在的 key 会把规则缓冲弄脏，
    -- 起图时引擎读规则失败直接退回大厅（就是那句「读取比赛规则错误」）。
    local function opt(k,v)
     local okG,cur=pcall(get,"commonOption",k)
     if not okG or cur==nil then return end
     pcall(set,"commonOption",k,v)
    end
    -- 不再夹到 50~300 / 5~30 分钟：设置页提供 5/10/25 分、1/2/3 分钟和「不限」，
    -- 夹取会把它们改掉。0 分 / 0 分钟表示「不限」，这一项不写。
    local score=tonumber(mr.score) or 0
    if score>0 then opt("scoreLimit",score) end
    local mins=tonumber(mr.minutes) or 20
    if mins>0 then opt("timeLimit",mins*60) end
    opt("matchStartTime",math.max(5,math.min(30,tonumber(mr.start) or 5)))
    local sp=math.max(0,math.min(2,tonumber(mr.spawn) or 2))
    -- 先把候选 key 读一遍，只有配方真的定义的才写。以前这里对 5 个候选 key
    -- 直接 set，不存在的也写 —— 正是把规则缓冲弄脏的那条路。
    for _,key in ipairs({"spawnProtectionTime","spawnProtection","respawnInvulnerabilityTime","invulnerabilityTime","spawnInvulnerability"}) do
     local okG,cur=pcall(get,"commonOption",key)
     if okG and cur~=nil then
      pcall(set,"commonOption",key,sp)
      local okV,val=pcall(get,"commonOption",key)
      if okV and tonumber(val)==sp then break end
     end
    end
    if (tonumber(mr.armor) or 1)==1 then opt("allowArmor",true) end
    if (tonumber(mr.radar) or 1)==1 then opt("radarAlwaysOn",1) end
    -- part_match 的其余规则项：-1 = 不写，交给模式自己的规则（老外 GAME 档同义）。
    local extra={
     {k='friendlyFire',f='friendlyFire'},{k='lives',f='numLives'},{k='health',f='maxHealth'},
     {k='respawn',f='respawnDelay'},{k='wins',f='winLimit'},{k='hardcore',f='hardcoreModeOn'},
     {k='headshots',f='headshotsOnly'},{k='killstreaks',f='allowKillstreaks'},
     {k='perks',f='allowPerks'},{k='killcam',f='showKillcam'}}
    for _,e in ipairs(extra) do
     local v=tonumber(mr[e.k])
     if v and v>=-0.5 then if v>3 then v=3 elseif v<0 then v=0 end opt(e.f,v) end
    end
    local ls=tonumber(mr.lastStand)
    if ls==0 or ls==1 then opt('lastStand',ls==1 and true or false) end
   end
   n(Dvar,"e3cb005036e0c0f")("#x3ef237da69bb64ef6",state.map)
   n(Engine,"b81a5136c5503e4")("xupdatepartystate",0)
   n(Lobby,"5f9b0f2b5d6708c")(true)
  -- 真正起图放到 __labPump（桥接上下文），见 startPending。
  return "local-play:rules-applied:"..Lab.loadingRecipe(state)
 end
 -- 自绘房间页的「开始游戏」：走同一条已验证 start(menu) 状态机。调用后页面立刻出栈，
 -- 下一拍 ProjectWZMMatchTick 看到 MainMenuMobile 才继续 hosting→create→…。
 rawset(_G,'ProjectWZMLanStart',function(menu) return start(menu) end)
end)
lab.matchInstalled=true
return "Local Play handler ready"

end)() end

-- 局域网主机（老外 gfx.txt:921-936 的 G.lanHost / G.lanStop，逐条对过来）：
-- 引擎自己的 SystemLink 大厅服务器就是主机：SetupSystemLinkDvars（含本机 SystemLink 配置）
-- -> xstartprivateparty（开 private party）-> xstartlobby（大厅服务器开始应答别人的 LAN 搜索）。
-- 停止主机按老外 2026-12-05 的结论：发 xstopprivatematchlobby（不发 xstopprivateparty，
-- 那会连主机自己的 party 一起停掉），1 秒后由 labTick 重新起私人大厅（老外 G.lobbyTick）。
-- 放在 match handler 的 IIFE 之外：那个块在 lab.matchInstalled 之后会直接 return，
-- 主机按钮不能因此消失（VM 重推一次就没了）。
do
 local function consoleEx(tag)
  return Lab.fn(rawget(_G,'Engine'),tag)
 end
 rawset(_G,"ProjectWZMLanHost",function()
  if rawget(_G,"ProjectWZMLanHosting")==true then lab.lanRoomDismissed=false return true end
  local stNow=rawget(_G,"ProjectWZMLanState")
  if type(stNow)=='table' and (stNow.hosting==true or stNow.hosting==1) then
   rawset(_G,"ProjectWZMLanHosting",true)
   lab.lanRoomDismissed=false
   return true
  end
  local ok,err=pcall(function()
   local ready=rawget(_G,'ProjectWZMSystemLinkReady')
   if type(ready)=='function' then local o,e=pcall(ready) if not o then error(e) end end
   local ex=consoleEx('b81a5136c5503e4')
   if type(ex)~='function' then error('no engine console') end
   local setDvar=Lab.fn(rawget(_G,'Dvar'),'2414681ecab880f')
   if type(setDvar)~='function' then error('missing dvar binding 2414681ecab880f') end
   ex('xstartprivateparty',0)
   -- RC64 notes：STOP HOSTING 会把大厅上限留成私人厅默认值；每次重开主机显式恢复局域网 16 人容量。
   setDvar('#x3818c699a5caaee4f',16)
   ex('xstartlobby',0)
  end)
  rawset(_G,"ProjectWZMLanHosting",ok and true or false)
  rawset(_G,"ProjectWZMLanHostErr",ok and nil or tostring(err))
  if ok then
   rawset(_G,"ProjectWZMLanRestartPartyAt",nil)   -- don't let a stop timer rebuild the room the user just opened
   rawset(_G,"ProjectWZMLanStopErr",nil)
   lab.lanRoomDismissed=false
   lab.lanRoomJoinAt=nil
   Lab.queue.push('lanhost','1')
  end
  return ok,err
 end)
 rawset(_G,"ProjectWZMLanStop",function()
  lab.lanRoomDismissed=true   -- 关房后禁止监督器在状态还没落盘的这一两拍把旧页面又打开
  local was=rawget(_G,"ProjectWZMLanHosting")==true
  local st=rawget(_G,"ProjectWZMLanState")
  local live=type(st)=='table' and (st.hosting==true or st.hosting==1)
  rawset(_G,"ProjectWZMLanHosting",false)
  rawset(_G,"ProjectWZMLanHostErr",nil)
  rawset(_G,"ProjectWZMLanStopErr",nil)
  if was or live then
   local ok,err=pcall(function()
    local ex=consoleEx('b81a5136c5503e4')
    if type(ex)~='function' then error('no engine console') end
    ex('xstopprivatematchlobby',0)
   end)
   rawset(_G,"ProjectWZMLanStopErr",ok and nil or tostring(err))
   -- 老外 G.lobbyTick：关厅 1 s 后把自己的私人大厅重新起来，否则菜单还挂着旧成员表。
   rawset(_G,"ProjectWZMLanRestartPartyAt",os.time()+1)
  end
  if was or live then Lab.queue.push('lanhost','0') end
  return true
 end)
end

-- ===========================================================================
-- 4.2：引导结束，切成「引擎自驱」
--   __labTick 由引擎自己的 UI 定时器调用（root:Wait(600)），常态逻辑在这里跑；
--   __labPump 由桥调用，只把待办（画质/陀螺仪/配装/日志）交给 JS。
--   两者都不再经过 loadstring：主体只解析过一次。
-- ===========================================================================
local function openFence(manager, name)
 pcall(function() FenceGroups[name]=nil end)
 for _,mi in ipairs(manager.menuInfoStack or {}) do
  if mi.name==name and mi.fenceGroup and not rawget(mi.fenceGroup,'__labPass') then
   local g=mi.fenceGroup
   rawset(g,'Frame',function(self) self._state=LUI.FenceGroup.STATE.pass end)
   rawset(g,'Passes',function() return true end)
   -- Same post-match online-services wait popup recovery as otherwzm 202612251347 defaultLua.
   for _,f in ipairs(g._fences or {}) do
    if type(f)=='table' and f._openedWaitPopup then
     LUI.FlowManager.RequestLeaveMenuByName(f._openedWaitPopup)
     f._openedWaitPopup=nil
    end
   end
   g._activeFenceIndex=nil
   rawset(g,'__labPass',true)
   rawset(_G,'__labFenceRepairs',(rawget(_G,'__labFenceRepairs') or 0)+1)
  end
 end
end
local function labTickBody()
  local manager=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
  local top=LUI.FlowManager.GetStackTop(manager)
  pcall(Lab.lanRoomTick,top)   -- [lan-room] 自动打开/刷新自绘房间页（boot_gate 的监督器）
  -- 引擎切菜单/回大厅会把统计源切回 ONLINE（离线档案就废了；也是 local-stats-reset 之前每拍报错的根）。
  -- 每拍读一次原生 getter，只有变了才重新钉本地模式：ProjectWZMSetLocalMode 就是原来那次 reset。
  local statSrc=native(Engine,"dabaa414ed6aabd")
  if statSrc(0)~=CoD.StatsSource.OFFLINE then
   local rel=rawget(_G,'ProjectWZMSetLocalMode')
   if type(rel)=='function' then rel() end
  end
  -- 栈顶变化才记一条：退局回大厅那一刻栈顶从局内菜单变回 MainMenuMobile / 空。
  -- 菜单重新压栈时引擎会新建一个 fenced 菜单项。fence 不打穿，top.menu 永远是 nil，
  -- 表现就是「回到大厅是空场景」。4.1b 靠每次 LoadFile('MainMenuMobile') 触发 prepare()
  -- 兜住这个；4.2 不再重载菜单，改由 tick 直接打穿 fence（更便宜，也不重建菜单）。
  if top and top.name and top.menu==nil then openFence(manager,top.name) end

  -- 4.4: 卡转圈自愈。只处理等待类弹窗，真正的错误弹窗原样留给玩家。
  do
   local pn=(top and top.name) or ''
   local slow=false
   if type(pn)=='string' and pn:find('popup',1,true)==1 then
    if pn:find('connect',1,true) or pn:find('waiting',1,true) or pn:find('loading',1,true) or pn:find('search',1,true) then slow=true end
   end
   if slow then
    if rawget(_G,'__labPopupName')~=pn then
     rawset(_G,'__labPopupName',pn) rawset(_G,'__labPopupTicks',0)
    end
    local pt=(rawget(_G,'__labPopupTicks') or 0)+1
    rawset(_G,'__labPopupTicks',pt)
    if pt==12 or (pt>12 and pt%120==0) then
     pcall(LUI.FlowManager.RequestLeaveMenuByName,pn,0)
     local t2=nil
     pcall(function() t2=LUI.FlowManager.GetStackTop(LUI.FlowManager.GetFlowManager(LUI.primaryRoot)) end)
     if t2 and t2.name==pn then
      pcall(LUI.FlowManager.RequestLeaveMenu,t2,0)
      pcall(LUI.FlowManager.PopMenuStackUpToMenu,t2)
     end
     rawset(_G,'__labPopupClosed',(rawget(_G,'__labPopupClosed') or 0)+1)
    end
   else
    rawset(_G,'__labPopupName',nil) rawset(_G,'__labPopupTicks',0)
   end
  end
  -- 空页面自救：引擎某个菜单没建起来就会一直 menu=nil（点任何无用按钮都可能掉进来）。
  -- 4.1b 是靠每 tick 重推脚本「顺手」把界面推回去；这里显式做：连续 ~5 秒没有 menu
  -- 就以递增间隔重新压一次大厅，压回来就清零。
  local phase=rawget(_G,'ProjectWZMMatchStart')
  local inMatch=type(phase)=='table' and phase.phase~='idle'
  if (not top) or top.menu==nil then
   if not inMatch then
    local n=(rawget(_G,'__labEmptyTicks') or 0)+1
    rawset(_G,'__labEmptyTicks',n)
    local name=(top and top.name) or 'MainMenuMobile'
    if n==8 or n==18 or n==40 then
     rawset(_G,'__labAutoLobby',(rawget(_G,'__labAutoLobby') or 0)+1)
     pcall(openFence,manager,name)
     pcall(LUI.FlowManager.RequestAddMenu,'MainMenuMobile',false,false,0)
    elseif n>40 then
     rawset(_G,'__labEmptyTicks',0)
    end
   end
  else
   rawset(_G,'__labEmptyTicks',0)
  end
  local en=lab.ensureLobby
  if type(en)=='function' then
   local okL,st=pcall(en,top)
   rawset(_G,'__labLobbyState',okL and st or ('lobby-error:'..tostring(st)))
  end
  -- 开局阶段推进（都在 tick 内，tick 由桥接的 pump 驱动）
  local ms=rawget(_G,'ProjectWZMMatchStart')
  if type(ms)=='table' then
   if ms.phase=='hosting' then
    ms.hostT=(ms.hostT or 0)+1
    if ms.hostT>=2 then ms.phase='create' end
   elseif ms.phase=='arming' then
    ms.armT=(ms.armT or 0)+1
    if ms.armT>=3 then
     ms.phase='startPending' ms.pendingAt=os.time()
     -- Upstream re-applies the BR sub-mode right before StartPrivateMatch; first writes can be cleared by lobby setup.
     if ms.mode=='br' then
      if type(ms.subModeValue)=='string' then pcall(function() native(Dvar,'e3cb005036e0c0f')('#x37611a2790a0bf7fe',ms.subModeValue) end) end
      Lab.queue.push('labzxp',ms.zombie and '1' or '0')
     end
    end
   end
  end
  -- 画质 dvar：渲染器初始化会盖掉第一遍，这里在 UI 起来之后补写一次。
  local ag=rawget(_G,'__labApplyGfx')
  if type(ag)=='function' then
   local okG,stG=pcall(ag)
   local status=okG and stG or ('error:'..tostring(stG))
   rawset(_G,'__labGfxApplyStatus',status)
   if not okG then Lab.log('gfx',stG) end
  end
  -- 语言/掉落/规则解锁是「一次性」逻辑，旧版每个 tick 都重跑一遍整段 chunk。
  -- 现在只在开场几拍跑，之后靠菜单重建重置计数（换场景/回大厅时再补一次）。
  local dsha=rawget(_G,'__labDsha')
  if type(dsha)=='function' then
   local dx=(rawget(_G,'__labDshaTicks') or 0)
   if dx<6 then
    rawset(_G,'__labDshaTicks',dx+1)
    pcall(dsha)
   end
  end
  -- 注意：ProjectWZMMatchTick 不在 UI 定时器里调（见 __labPump）。
  -- 4.1b 是在桥接（lua_pcall 返回）上下文里调的；换成 root:Wait 回调后，
  -- 引擎的大厅状态机不会再切到「即将开始比赛」，点开始游戏等于没反应。
  -- 3D 场景只在菜单真正回到前台时建一次；重复建会把渲染对象挂在已释放节点上
  if top and top.menu and top.onTop and not top.opening and top.name=='MainMenuMobile' and
     DataSources.frontEnd.frontend3D.isSceneRenderable:GetValue(0) then
   if lab.lastVisibleMenu~=top.menu then
    pcall(MainMenuMobileUtils.Set3DScene,top.menu,0)
    pcall(MainMenuMobileUtils.DisplayMainOperators,top.menu,0)
    lab.lastVisibleMenu=top.menu
    lab.pendingPreviewRefresh=false
   elseif lab.pendingPreviewRefresh then
    -- 换人物/皮肤后引擎只写了档案，3D 预览还挂着旧模型：这里补一次重建。
    pcall(MainMenuMobileUtils.DisplayMainOperators,top.menu,0)
    lab.pendingPreviewRefresh=false
   end
  elseif top and top.menu then
   lab.lastVisibleMenu=nil
  end
 if not lab.operatorCount then lab.operatorCount=#OPERATOR.GetAllOperatorsDataTable(0) end
 -- 停止局域网主机后 1 秒把本机私人大厅拉回来（只在主菜单且不在局内）。
 local lanRestartAt=rawget(_G,'ProjectWZMLanRestartPartyAt')
 if lanRestartAt and os.time()>=lanRestartAt then
  local inMatchNow=false
  pcall(function() inMatchNow=CONDITIONS.InGame() and true or false end)
  if not inMatchNow then
   rawset(_G,'ProjectWZMLanRestartPartyAt',nil)
   local ex=Lab.fn(rawget(_G,'Engine'),'b81a5136c5503e4')
   if type(ex)=='function' then
    local okR=pcall(ex,'xstartprivateparty',0)
    if okR then pcall(n,Dvar,'2414681ecab880f','#x3818c699a5caaee4f',16) end
    Lab.log('lan-restart','fired|ok='..tostring(okR))
   end
  end
 end
-- 局域网页面的实时刷新：页面自己注册，关页时清掉；没开页面时这里什么都不做。
 local lanTick=rawget(_G,'ProjectWZMLanPageTick')
 if type(lanTick)=='function' then pcall(lanTick) end
 -- 下载页同理：页面自己注册，关页时清掉。
 local dlTick=rawget(_G,'ProjectWZMDownloadTick')
 if type(dlTick)=='function' then pcall(dlTick) end
 -- 局内 HUD 形态（主机版 / 手游版）：HUD 模块定义在后面，所以走 _G 回调，不用词法作用域里的 Lab。
  local hudTick=rawget(_G,'__labHudTick')
  -- 只认有名字的菜单（暂停/配装/结算）。局内 HUD 自己也可能在栈上但没有 name，
  -- 旧判定用 top.menu 会把它当成「有菜单压着」，重建计数永远到不了 5（老外用 topName）。
  if type(hudTick)=='function' then pcall(hudTick,(top and top.name) and true or false) end
end
local function labTick()
 local ok,err=pcall(labTickBody)
 if not ok then rawset(_G,'__labTickError',tostring(err)) end
end
rawset(_G,'__labTick',labTick)

-- ============================================================================
-- 大厅骨架：照 work/tmp/foreign/gfx.lua 搬过来，本轮只做「主菜单清理」这一件事。
--   初始化：老外是模块顶层的 G 表和 G.nf 状态（gfx.lua:1250-1253），这里对应局部表 Lab。
--   入口：  Lab_LobbyInit（引导期调一次，只建状态，不碰 UI 树）
--   每拍：  Lab_LobbyTick（由 labHookTick 每拍调用）
--   门控：  gfx.lua:5515-5517（G.tick 开头）——LUI / primaryRoot / FlowManager 缺一即返回；
--           菜单栈为空（top 或 top.menu 为 nil）也直接返回，本拍不做任何树操作。
--   取栈顶：gfx.lua:781-786（topMenu）
--   清理：  gfx.lua:5568（MainMenuMobile 上调 G.hideHub）+ gfx.lua:1237-1327（本体）
-- 和老外的唯一差别：hideHub 每个菜单只跑一次，状态挂在 menu 对象上（老外每拍跑，
-- 靠 nfPin 第二次 return）；布局还没建好就不打标记，下一拍再来。
-- gfx.lua:1254/1295-1301 的计数与 nfReport 没搬：那两段只往 G.log 写，我们这边没有对应通道。
-- ============================================================================
Lab=Lab or {}                                     -- 老外的 G（gfx.lua:195）；表由 boot_core 建立
                                                  -- （不能整体替换：core 的一次性安装/队列/缓存都在上面）
