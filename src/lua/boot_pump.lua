-- ==== lab hook：直接把事件挂到 CP(StoreButton) 上，不劫持全局菜单请求 ====
-- 下面四个是每拍都要用的纯函数：原来定义在 labHookTick 里，每个 tick 重建一次闭包
-- （findById 每调用一次还要再建一个递归闭包，大厅一拍 3 次）。挪到 chunk 级，泵里不再分配。
local function walkById(e,d,id)
 if d>7 then return nil end
 local c=nil pcall(function() c=e:getFirstChild() end)
 local n=0
 while c and n<160 do
  n=n+1
  local cid=nil pcall(function() cid=c.id end)
  if cid==id then return c end
  local r=walkById(c,d+1,id)
  if r then return r end
  local nx=nil pcall(function() nx=c:getNextSibling() end)
  c=nx
 end
 return nil
end
local function findById(root,id)
 return walkById(root,1,id)
end
local function ensureCfg()
 local mod=Lab.pageModule()
 if type(mod)=='table' and type(mod.buildCfg)=='function' and not MenuBuilder.IsTypeRegistered('labcfgmenu') then
  pcall(MenuBuilder.registerType,'labcfgmenu',mod.buildCfg)
 end
 return MenuBuilder.IsTypeRegistered('labcfgmenu')
end
local function openCfg()
 rawset(_G,'__labClickN',(rawget(_G,'__labClickN') or 0)+1)
 if not ensureCfg() then
  rawset(_G,'ProjectWZMPageError','cfg-nocfg:'..tostring(MenuBuilder.IsTypeRegistered('labcfgmenu')))
  return false
 end
 FenceGroups['labcfgmenu']=nil
 local ok,err=pcall(LUI.FlowManager.RequestAddMenu,'labcfgmenu',false,false,0)
 if not ok then rawset(_G,'ProjectWZMPageError','cfg-open:'..tostring(err)) end
 return ok
end
rawset(_G,'ProjectWZMLabOpenCfg',openCfg)
local function defer(fn)
 if type(LUI.timer)=='function' then pcall(LUI.timer,0.01,fn) else pcall(fn) end
end
-- 页面页签入口。PC hub 的四种卡和「地图/模式」按钮都走这里：
-- 只置 pageTab 再开页，不在这里拼任何 UI。
local function openTab(tab)
 defer(function()
  local l2=rawget(_G,'ProjectWZMLocalCustomization')
  if type(l2)=='table' then l2.pageTab=tab end
  if type(l2)~='table' or type(l2.openSelectionPage)~='function' then
   Lab.log('opentab:no-lab')
   return
  end
  local ok,res=pcall(l2.openSelectionPage)
  res=(ok and tostring(res)) or ('ERR:'..tostring(res))
  if res~='page-opened' then Lab.log('opentab',res) end
 end)
end
-- PC hub 的 deps 需要运行期拿到这个函数（定义位置在 PC hub 块之后），挂到 _G 上。

rawset(_G,'__labOpenPageTab',openTab)
local function labHookTick()
 -- 一拍只取一次栈顶（core §7）：清空上一拍缓存，Lab_LobbyTick 与后面的按钮绑定共用这一次。
 -- 放在 hook 里而不是 labPump 里：boot_page 还会直接 pcall(__labHookTick)（菜单建好那一拍），
 -- 那条路径不在泵里，清在这里才不会拿到上一拍的菜单引用。
 Lab.frame()
 if type(Lab.lobbyKeepTick)=='function' then pcall(Lab.lobbyKeepTick) end local L=rawget(_G,'LUI')
 -- 大厅骨架：门控全在 Lab_LobbyTick 里（LUI / FlowManager / 菜单栈）。
 -- 旧版这里是 if not L ... then return end：UI 库没齐时**整段引导体从这里退出**，
 -- __labPump 因此没注册上（state.json 的 fn:false），桥判成 VM 重建 → 重推 → 死循环。
 if L and type(L.FlowManager)=='table' then Lab_LobbyTick() end
 -- 人机数量接管（保持）
 local a=rawget(_G,'ProjectWZMBotAssign')
 if type(a)=='function' and rawget(_G,'__labBotWrappedFn')~=a then
  local function apply(fn,en)
   local Lb=rawget(_G,'Lobby')
   if type(Lb)~='table' then return 'no-lobby' end
   -- 这里不再写配装：这段代码跑在「点开始游戏」的调用栈里，1371 次档案写入
   -- 会把地图加载按住（表现就是开局卡死）。配装改在大厅菜单出现时补写。
   -- 阵营按队伍编号写，不再读引擎返回值猜。
   -- 原生函数按哈希前缀取：走 core 的缓存，命中时不再每拍做一次线性扫。
   local set=Lab.fn(Lb,'e91bda4a0c29fab')
   local skill=Lab.fn(Lb,'398f97ff7edb8b4')
   if type(set)~='function' then return 'no-setter' end
   -- 阵营由 party 决定；起图前用 party_requestTeam 钉住（见 pinHostTeam）。
   -- 玩家那一队（team 2 = Friendly）拿我方人数，对面（team 1 = Enemy）拿敌方人数。
   -- 页面「你的阵营」优先（2 特别小组 / 1 战术核心），没设过才退回上次钉住的值。
   local labCfg=rawget(_G,'ProjectWZMLocalCustomization')
   local team=tonumber(labCfg and labCfg.side) or tonumber(rawget(_G,'ProjectWZMHostTeam')) or 2
   if team~=1 and team~=2 then team=2 end
   local mode=(rawget(_G,'ProjectWZMMatchStart') or {}).mode or (labCfg and labCfg.mpMode) or 'war'
   local isf=rawget(_G,'ProjectWZMIsFFAMode')
   local ffa=type(isf)=='function' and isf(mode)==true
   local pin=rawget(_G,'__labPinHostTeam')
   local pinned,pinErr=false,nil
   if not ffa and type(pin)=='function' then pinned,pinErr=pin(team) end
   local teams=Lb.BotTeams
   if type(teams)~='table' then return 'no-teams' end
   local fff,eee=fn,en
   if ffa then fff,eee=0,0 elseif team~=2 then fff,eee=en,fn end
   -- 老外 defaultLua:905-906：引擎档位一律 min(d,3)（5=REALISTIC 也落 3）。
   local d=tonumber(rawget(_G,'ProjectWZMMatchDifficulty')) or 0
   if d<0 then d=0 elseif d>3 then d=3 end
   pcall(function()
    set(teams.FFA,ffa and (fn+en) or 0) set(teams.Friendly,fff) set(teams.Enemy,eee)
    if type(skill)=='function' then if ffa then skill(teams.FFA,d) end skill(teams.Friendly,d) skill(teams.Enemy,d) end
   end)
   rawset(_G,'ProjectWZMTeamPlan',{host=team,mine=fn,theirs=en,friendly=fff,enemy=eee,ffa=ffa,pinned=pinned})
   return 'bots:team='..team..':f='..tostring(fff)..'/e='..tostring(eee)..'/ffa='..tostring(ffa)..'/pin='..tostring(pinned)..(pinErr and ('/'..tostring(pinErr)) or '')
  end
  local function ours2(a1,a2)
   -- 参数优先（泵会把 state.botFriendly/botEnemy 传进来），其次页面全局，
   -- 最后读 lab（重启后还没进过选择页时只有这个是对的）。
   local ff=tonumber(a1) or tonumber(rawget(_G,'ProjectWZMFriendlyBots'))
   local ee=tonumber(a2) or tonumber(rawget(_G,'ProjectWZMEnemyBots'))
   if ff==nil or ee==nil then
    local lb=rawget(_G,'ProjectWZMLocalCustomization')
    if type(lb)=='table' then
     if ff==nil then ff=tonumber(lb.friendlyBots) end
     if ee==nil then ee=tonumber(lb.enemyBots) end
    end
   end
   if ff==nil and ee==nil then return a(a1) end
   return apply(ff or 5,ee or 6)
  end
  rawset(_G,'__labBotWrappedFn',ours2)
  rawset(_G,'ProjectWZMBotAssign',ours2)
 end
 -- 大厅：绑定 CP 按钮 + 改文案
 -- 栈顶这一拍已经由 Lab_LobbyTick 问过引擎了：Lab.top 在拍内缓存（core §7），不再过第二次 JNI。
 local ok,top=Lab.top()
 if ok and top and top.name=='MainMenuMobile' and top.menu then pcall(Lab.lanGuardTick,top) end
 -- 只在大厅菜单本身是栈顶时干活（Beta8 原样）。栈顶不是 MainMenuMobile 时整段不碰 UI：
 -- 旧版在这里放宽成「任意栈顶 + 缓存菜单」，于是整场对局每拍都拿着上一场景的 menu 引用
 -- 递归查找、对已销毁的 Label/Icon 调 SetAlpha/setText —— pcall 兜不住原生空指针，
 -- 这是「局内用连杀奖励」「退局回大厅」两处闪退共同的入口。功能没删，只是不再越界跑。
 if not (ok and top and top.name=='MainMenuMobile' and top.menu) then return end
 local menu=top.menu
 -- ==== 界面风格：PC 时用老外那套完整 hub 覆盖大厅（原生控件继续藏）====
 -- 契约见 docs/reverse/PC-HUB-CONTRACT.md：缺动作时按钮显示「未接线」，不静默吞掉。
 local pm=Lab.pageModule()
 do local mm=rawget(_G,'__labMergeMapPacks') if mm then pcall(mm) end end
 if lab.uiStyle=='pc' and type(pm)=='table' and type(pm.buildHubPC)=='function' then
  if not menu.__labPcHub then
   -- 只有「这张菜单第一次见到 hub」才走这里：两棵子树各走一遍、四个闭包、deps 表都只建一次。
   -- 旧版把这些放在每拍路径上，等于每 600 ms 重走一遍 tabNavigator/SettingsButton。
   local L2=menu.MobileMainHubLayout
   local P2=L2 and L2.MobilePlayPanel
   local playBtn=P2 and P2.MobilePlayButton
   local nav=findById(menu,'tabNavigator')
   local function press(w)
    if not w then return false end
    return (pcall(function() w:processEvent({name='button_action',controller=0,target=w}) end))
   end
   -- 页面页签只有 map/basic/adv/br/match/join/download；PC hub 的四种卡按真实落点映射：
   -- 地图→地图页；模式/人机→基本页；规则→高级页。
   local TAB_OF={map='map',mode='basic',bots='basic',rules='adv'}
   -- openTab 已是 chunk 级 local（本文件开头），这里仍经 _G 取：deps 在运行期才回调它。
   local function openPageTab(tab)
    local f=rawget(_G,'__labOpenPageTab')
    if type(f)=='function' then f(tab) end
   end
   local function openKind(kind)
    openPageTab(TAB_OF[kind] or 'basic')
   end
   local deps={
    lab=lab,
    press=press,
    android=true,
    openTab=openKind,
    openSection=function() openPageTab('basic') end,
    openCfg=openCfg,
    settings=findById(menu,'SettingsButton'),
    gear=(nav and findById(nav,'tab3')) or nil,
    openLan=function() openPageTab('join') end,
    start=function()
     if not playBtn then return nil end
     press(playBtn)
     local ms=rawget(_G,'ProjectWZMMatchStart')
     if type(ms)=='table' and ms.phase and ms.phase~='idle' then return 'started' end
     return 'opened'
    end,
    -- 取消：只在我们自己的开局状态机还没把地图交出去（started~=true）时成立。
    cancelStart=function()
     local ms=rawget(_G,'ProjectWZMMatchStart')
     if type(ms)~='table' then return false end
     if ms.started then return false end
     if ms.phase=='idle' or ms.phase==nil then return false end
     ms.phase='idle' ms.started=nil ms.pendingAt=nil ms.hostT=nil ms.armT=nil
     return true
    end,
    startPhase=function() return rawget(_G,'ProjectWZMMatchStart') end,
    -- PH.side 的 0=特别小组/1=战术核心 只给 PC 大厅显示用；存档/起图唯一真源是
    -- lab.side 的 2=特别小组/1=战术核心。旧版 deps 读写 lab.teamSide 这个死字段，
    -- PC 大厅怎么点都不会影响起图，这次接到 lab.side + team_side 存档上。
    side=function() return (tonumber(lab.side)==1) and 1 or 0 end,
    sideSet=function(s)
     local want=(tonumber(s)==1) and 1 or 2
     if lab.side~=want then
      lab.side=want
      rawset(_G,'ProjectWZMHostTeam',want)
      if type(lab.rendererOptions)=='table' then lab.rendererOptions.team_side=want end
      lab.pendingSettings=true
     end
    end,
    section=function() return lab.section end,
    name=function() return Lab.cleanName(rawget(_G,'ProjectWZMLabPlayerName') or '') end,
   }
   local okHub,hub=pcall(pm.buildHubPC,menu,deps)
   if okHub and hub then menu.__labPcHub=hub
   else Lab.log('pchub',hub) end
  end
  if menu.__labPcHub and type(pm.pcHubTick)=='function' then pcall(pm.pcHubTick,menu) end
 elseif menu.__labPcHub then
  -- 切回手机风格：把原生控件的 alpha/输入还原，再丢掉 hub 引用。
  if type(pm)=='table' and type(pm.pcUnhub)=='function' then pcall(pm.pcUnhub,menu) end
  menu.__labPcHub=nil
 end
 if rawget(_G,'__labSbMenu')~=menu then
  rawset(_G,'__labSbMenu',menu)
  rawset(_G,'__labSbBound',nil)
  rawset(_G,'__labSbLabel',nil)
  rawset(_G,'__labSbTick',0)
  -- 菜单重建 = 引擎按自己的默认值重读了一遍画质：要再补一次。
  rawset(_G,'__labGfxSigT',nil)         -- 下一次大厅 tick 重新应用画质/平滑
  rawset(_G,'__labDshaTicks',0)
 end
 -- 已绑定且菜单没换：除了每 20 拍（约 8 秒）补一次文案，不再遍历菜单树。
 -- 旧版每拍都从大厅根节点递归找 StoreButton，200 多个子节点 × 7 层，是泵里最贵的一段。
 local tick=(rawget(_G,'__labSbTick') or 0)+1
 rawset(_G,'__labSbTick',tick)
 local bound=rawget(_G,'__labSbBound')
 if bound then
  -- 引擎自己会把这个按钮的文字改回去（看到的是个计数），所以每拍用缓存引用再写一次；
  -- 不重新走树（那才是贵的部分），菜单一换就把缓存丢掉。
  local l=rawget(_G,'__labSbLabel')
  if l then pcall(function() l:setText('选项') end) end
  if (tick%20)~=0 then return end
  -- 每 20 拍（约 12 s）复查一次绑定还在不在：一次 getParent 就够。
  -- 旧版这里把 200+ 节点的整棵树重走一遍（约 600 次 pcall），只为发现「按钮被引擎重建了」。
  local alive=false
  pcall(function() alive=bound:getParent()~=nil end)
  if alive then return end
  rawset(_G,'__labSbBound',nil)
  rawset(_G,'__labSbLabel',nil)
 end
 local sb=findById(menu,'StoreButton')
 if not sb then return end
 if rawget(_G,'__labSbBound')~=sb then
  rawset(_G,'__labSbBound',sb)
  rawset(_G,'__labSbLabel',nil)
  pcall(function()
   sb:registerEventHandler('button_action',function()
    -- 走全局：设置入口在下面的 overlay 分支里被替换（openCfg 是旧菜单页的路径）。
    local fn=rawget(_G,'ProjectWZMLabOpenCfg')
    if type(fn)=='function' then pcall(fn) end
    return true
   end)
  end)
  pcall(function()
   sb:registerEventHandler('button_action_disable',function() pcall(openCfg) return true end)
  end)
 end
 local lb=findById(sb,'Label')
 if lb then
  -- 引擎每拍会把文字改回它自己的（一个计数）；缓存引用写回 _G，稳态每拍用同一个对象改字，
  -- 不再每次重走树。缓存一直是 nil 时这行等于没有，20 拍复查又提前 return，文字就再也不变了。
  rawset(_G,'__labSbLabel',lb)
  pcall(function() lb:SetAlpha(1) end)
  -- 两个字比四个字稳（四字会把按钮挤满），字号提到 32、靠左。
  pcall(function() lb:setText('选项') end)
  pcall(function() lb:SetFontSize(32*_1080p) end)
  pcall(function() lb:SetAlignment(LUI.Alignment.Left) end)
 end
 local ic=findById(sb,'Icon')
 if ic then pcall(function() ic:SetAlpha(0) end) end
end
-- 错误监视：任何一拍里的 Lua 错误都带 traceback 抛出去，由 harness 写进 state.json 的 r。
-- 这是诊断插桩（定位完删），不是兜底：不吞错、不改流程，只是让错因可见。
local function labErr(e)
 return tostring(e)..'\n'..tostring(debug.traceback('',2)):gsub('\n','  |  ')
end
rawset(_G,'__labErr',labErr)
Lab_LobbyInit()
-- 每拍钩子不吞异常：首个错误由 __labPump 下一拍作为 ui: 报告，相同错误只报一次。
local lastHookErr=''
rawset(_G,'__labHookTick',function()
 local ok,err=xpcall(labHookTick,labErr)
 if not ok then local s=tostring(err):gsub('\n','  |  '):sub(1,180) if s~=lastHookErr then lastHookErr=s Lab.log('tick',s) end else lastHookErr='' end
end)
pcall(labHookTick)

-- ============================================================================
-- 泵的拍内事项：开局状态机 / ProjectWZMMatchTick / 待办出口。
-- 三者按名字登记进 core 层（Lab.tick / Lab.queue），labPump 主体只剩
-- Lab.once.runAll() + Lab.tick.due() + Lab.queue.drain()；
-- 每个字符串的产生条件、顺序、格式都与改造前的 if 链逐字一致。
-- ============================================================================
local function tickMatchStart()
 local ms0=rawget(_G,'ProjectWZMMatchStart')
 if type(ms0)=='table' and ms0.phase=='startPending' then
  -- v4.1：写完规则/地图 dvar 后要等主机把配方发布出去再起图。立刻
  -- StartPrivateMatch 时引擎读到的还是旧状态，佛丹斯科会报 DEV ERROR 72232 并崩溃。
  if (os.time()-(ms0.pendingAt or 0))<1 then return 'local-play:waiting-party' end
  -- 先写本局难度，再让 BotAssign 包装读；旧顺序先用全局里的上一局档位、写错了才改。
  rawset(_G,'ProjectWZMMatchDifficulty',ms0.difficulty)
  local _plan=nil
  if ms0.mode=='br' then
   local _br=rawget(_G,'ProjectWZMBrAssign')
   if type(_br)=='function' then local okp,rr=pcall(_br,ms0.playerCount) if okp then _plan=rr end end
  else
   local _ab=rawget(_G,'ProjectWZMBotAssign')
   if type(_ab)=='function' then local okp,rr=pcall(_ab,ms0.botFriendly,ms0.botEnemy) if okp then _plan=rr end end
  end
  ms0.phase='loading'
  ms0.started=true   -- 老外 defaultLua:938：从这里开始地图要加载了，cancel() 失效
  ms0.botsFixed=nil
  -- v4.1 的 BR 起图方式：放在大厅菜单计时器里延迟 1.5 s，让主机先把刚写的
  -- 配方/地图/人数发布出去。在桥接上下文里同步 StartPrivateMatch 时，佛丹斯科
  -- 会读到旧的大厅状态，引擎报 DEV ERROR 72232 并在错误路径里崩掉。
  if ms0.mode=='br' then
   local flow=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
   local top=flow and LUI.FlowManager.GetStackTop(flow)
   local menu=top and top.menu
   if menu then
    menu:Wait(1500).onComplete=function() pcall(MP_COMMON.StartPrivateMatch,0) end
    return 'local-play:match-start-queued'
   end
  end
  local ok,err=pcall(MP_COMMON.StartPrivateMatch,0)
  -- 起图失败立刻回 idle：否则 phase 停在 loading，按钮在兜底超时前不响应；
  -- 兜底超时又会把正在加载的一局重置成 idle，形成「点两次开两局」。
  if not ok then ms0.phase='idle' ms0.startedAt=nil end
  return 'local-play:started:'..tostring(ok)..':'..tostring(err)..(_plan and ('/plan:'.._plan) or '')
 end
end

local function tickMatch()
 local mt=rawget(_G,'ProjectWZMMatchTick')
 if type(mt)=='function' then
  local okR,r=pcall(mt)
  if okR and r then return r end
 end
end

-- 待办出口：页面只置标记（lab.pendingName / pendingSettings / …），这里按改造前的
-- 检查顺序把第一条搬进 Lab.queue。一次只产出一条：桥一拍只带回一条字符串。
local function pullOutbox()
 if lab.pendingName then
  local nm=lab.pendingName lab.pendingName=nil
  nm=Lab.cleanName(nm)
  if nm~='' then Lab.queue.push('player-name',nm) end
  return true
 end
 if lab.pendingGyro then
  lab.pendingGyro=nil
  local sm=tonumber(rawget(_G,'ProjectWZMGyroSmooth')) or 1
  -- 灵敏度交给游戏设置，载荷里只剩平滑。
  Lab.queue.push('gyro-cfg',sm)
  return true
 end
 if lab.pendingSensorHz then
  local h=lab.pendingSensorHz lab.pendingSensorHz=nil
  rawset(_G,'ProjectWZMSensorHz',h)
  Lab.queue.push('sensor-hz',h)
  return true
 end
 if lab.pendingRenderPct then
  local v=lab.pendingRenderPct lab.pendingRenderPct=nil
  Lab.queue.push('render-pct',v)
  return true
 end
 if lab.exportLogs then lab.exportLogs=nil Lab.queue.push('export-logs') return true end
 if lab.pendingTextureQuality~=nil then
  local q=lab.pendingTextureQuality lab.pendingTextureQuality=nil
  Lab.queue.push('local-texture-quality',q)
  return true
 end
 if lab.pendingVerdanskLog==nil then lab.pendingVerdanskLog=rawget(_G,'ProjectWZMVerdanskLog') end
 if lab.pendingVerdanskLog then
  local s=lab.pendingVerdanskLog lab.pendingVerdanskLog=nil
  rawset(_G,'ProjectWZMVerdanskLog',nil)
  Lab.queue.push('verdansk-gate',s)
  return true
 end
 -- 经典地图安装：页面只置标记，泵把 'labominstall:<ref>' 交回桥（harness 的安装器认这个前缀）。
 if lab.pendingOldMap then
  local ref=lab.pendingOldMap lab.pendingOldMap=nil
  Lab.queue.push('labominstall',ref)
  return true
 end
 -- 设置持久化：页面每次改选择只置一个脏标记，这里把设置 JSON 的缓存标脏、排一条
 -- settings-save，桥收到之后写 local-settings.json。
 if lab.pendingSettings then
  lab.pendingSettings=nil
  Lab.cache.mark('settings')
  Lab.queue.push('settings-save')
  return true
 end
 if lab.persistence then
  -- v3.5 的一次性上报：restored/failed/mismatch 三个数进 state.json，
  -- 现场就能判断是“没采集到”还是“采集到但写不进去”。
  if not lab.persistenceProbe and type(lab.persistence.stats)=='function' then
   local s=lab.persistence.stats()
   lab.persistenceProbe='restored='..tostring(s.restored)..';failed='..tostring(s.failed)..';mismatch='..tostring(s.mismatch)
   Lab.queue.push('persistence-probe',lab.persistenceProbe)
   return true
  end
  -- drain 是泵里唯一一处对"外部表字段"的直接调用：persistence 存在但 drain 没装上
  -- （旧 VM 的表、或块在装到一半被换掉）时，这里就是 "attempt to call a nil value"，
  -- 而泵一死整个 UI 就停摆。改成显式检查 + 报告，不再让一拍异常带走整条泵。
  if type(lab.persistence.drain)~='function' then
   Lab.log('equip-drain-missing')
   lab.persistence=nil
  else
   local okD,pending=pcall(lab.persistence.drain)
   if not okD then
    Lab.log('equip-drain',pending)
  elseif pending then
   Lab.queue.push('equipment-save',pending)
   return true
  end
 end
end
 -- 阵营保持：只在多人、前厅、主持且非 FFA 时给 JS 发 want。0 会立刻停掉 sideKeep。
 do
  local want=0
  local isFFA=rawget(_G,'ProjectWZMIsFFAMode')
  if lab.gameMode=='mp' and not (type(isFFA)=='function' and isFFA(lab.mpMode or 'war')) then
   local inGame=false
   pcall(function() inGame=CONDITIONS.InGame() and true or false end)
   -- 与 otherwzm gfx:2162-2172 同义：只有真正的 guest 不发 sidekeep；
   -- 本地单人房（solo）/host 都允许，统一走 ProjectWZMLanRole 的 roster 判定。
   local side=tonumber(lab.side)
   if side~=1 and side~=2 then side=2 end
   if lanRoomRole()~='guest' and not inGame then want=side end
  end
  if rawget(_G,'__labSideKeepSent')~=want then
   rawset(_G,'__labSideKeepSent',want)
   rawset(_G,'ProjectWZMSideKeepWant',want)
   Lab.queue.push('sidekeep',tostring(want))
   return true
  end
 end
 -- 页面 LAN 管理命令（lobby_kick 等）：独立于 baseline 的 200 字 split 通道，整条交给 JS。
 if lab.lanAdminCmd then
  local c=lab.lanAdminCmd lab.lanAdminCmd=nil
  Lab.queue.push('lanadmin',c)
  return true
 end
 return false
end

local function labPump()
 xpcall(__labHookTick, labErr)
 -- tick 也必须由桥接驱动。之前只靠 root:Wait(600) 的 beat：
 -- 引擎换场景后 primaryRoot 被替换，arm() 仍然返回成功但回调永远不来，
 -- beat 静默死掉 → 栅栏没人打穿、大厅没人绑 → 直接黑屏。
 local pc=(rawget(_G,'__labPumpCount') or 0)+1
 rawset(_G,'__labPumpCount',pc)
 if pc%2==1 then
  local tk=rawget(_G,'__labTick')
  if type(tk)=='function' then pcall(tk) end
 end
 -- 一拍三件事：问一遍到期事项（开局状态机 / matchTick）→ 从待办队列带回一条字符串
 -- → 最后才重试没就绪的一次性安装。if 链已经收进 core 层，顺序与格式不变。
 -- 安装点放最后：它抛错仍然从 __labPump 以 ERR: 露出（不吞），但不会再把 tick/待办饿死 ——
 -- 之前一个 pending 安装点每拍报错，ProjectWZMMatchTick 就再也跑不到，开始按钮永远灰。
 local r=Lab.tick.due()
 if r then return r end
 local m=Lab.queue.drain()
 if m then return m end
 Lab.once.runAll()
 -- 兜底：引擎定时器要是没在跑（菜单整体重建时 root 会换），这里补一次
 local beat=rawget(_G,'__labBeatCount') or 0
 if beat==(rawget(_G,'__labLastPumpBeat') or -1) then labTick() end
 rawset(_G,'__labLastPumpBeat',beat)
end
-- 按名字登记：chunk 在同一 VM 里重推时只换新闭包，不会重复执行。
Lab.tick.add('match-start',tickMatchStart)
Lab.tick.add('match-tick',tickMatch)
Lab.queue.source('outbox',pullOutbox)

-- 泵抛错要和「全局没了」分开：桥只看 "ERR:" 前缀，退避而不重推引导体。
-- 桥注入的 __labTrace 只认 "xxx.lua:行号"，而我们是 loadstring 出来的 chunk
-- （chunk 名是 [string "..."]），匹配不到，真机日志里就只剩
-- "attempt to call a nil value"（beta4：76 次，8 个机型）。这里自己取行号。
local function labTraceLoc(e)
 local head=tostring(e):gsub('%s+$','')
 if type(debug)~='table' or type(debug.traceback)~='function' then return head end
 local t=tostring(debug.traceback('',2))
 local a,b,c=t:match(':(%d+):.-:(%d+):.-:(%d+):')
 if a then return head..' @'..a..'<'..b..'<'..c end
 local one=t:match(':(%d+):')
 if one then return head..' @'..one end
 return head
end
rawset(_G,'__labPump',function()
 local hn=rawget(_G,'__labHudNote')
 if hn~=nil then rawset(_G,'__labHudNote',nil) return 'hud:'..tostring(hn) end
 local e=rawget(_G,'__labLastErr')
 if e~=nil then rawset(_G,'__labLastErr',nil) return 'ui:'..tostring(e) end
 local ok,v=xpcall(labPump,labTraceLoc)
 if ok then return v end
 return 'ERR:'..tostring(v)
end)

local lobbyState=rawget(_G,'__labLobbyState')
-- 短路径：只重跑 ensureLobby。还在等前端菜单/场景时返回 waiting-lobby；模式卡一出现就返回 nil
-- 落回完整引导，让后半段建立 ProjectWZMMatchStart / 开局处理器，再在文件末尾报 boot-ok。
do
 local l=rawget(_G,'ProjectWZMLocalCustomization')
 if type(l)=='table' and type(l.ensureLobby)=='function' then
  rawset(_G,'__labLobbyProbe',function()
   local lab2=rawget(_G,'ProjectWZMLocalCustomization')
   if type(lab2)~='table' or type(lab2.ensureLobby)~='function' then return nil end
   local ok,st=pcall(lab2.ensureLobby)
   if not ok then return nil end
   rawset(_G,'__labLobbyState',st)
   -- 模式卡刚绑上时不能在这里直接报 boot-ok：引导体后半段还要按 mapChoiceButton
   -- 建立 ProjectWZMMatchStart / 开局处理器（缺了它「开始游戏」永远是灰的）。
   -- 返回 nil 落回完整引导，让后半段跑完；只有真正还在等菜单的场景才走短路径。
   if lab2.mapChoiceButton then return nil end
   return 'waiting-lobby:'..tostring(st)
  end)
 end
end
if lab.mapChoiceButton then
 rawset(_G,'__labBoot310',true)
 return 'boot-ok:'..tostring(lab.selectedMap)..';lobby='..tostring(lobbyState)
end
return 'waiting-lobby:'..tostring(lobbyState)
