-- ==== lab hook：直接把事件挂到 CP(StoreButton) 上，不劫持全局菜单请求 ====
-- 下面四个是每拍都要用的纯函数：原来定义在 labHookTick 里，每个 tick 重建一次闭包
-- （findById 每调用一次还要再建一个递归闭包，大厅一拍 3 次）。挪到 chunk 级，泵里不再分配。
-- 共享 pcall 目标：热路径不再为每个节点/每拍新建访问器闭包。
local pcArg={first=function(e) return e:getFirstChild() end,next=function(e) return e:getNextSibling() end,
 id=function(e) return e.id end,inGame=function(c) return c.InGame() and true or false end}
local function walkById(e,d,id)
 if d>7 then return nil end
 local ok,c=pcall(pcArg.first,e)
 if not ok then c=nil end
 local n=0
 while c and n<160 do
  n=n+1
  local okid,cid=pcall(pcArg.id,c)
  if okid and cid==id then return c end
  local r=walkById(c,d+1,id)
  if r then return r end
  local okn,nx=pcall(pcArg.next,c)
  if okn then c=nx else c=nil end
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
 -- 手机大厅的选项入口继续由公共泵驱动；PC 大厅由 boot_mw2ui 单独接管。
 do local mm=rawget(_G,'__labMergeMapPacks') if mm then pcall(mm) end end
 if rawget(_G,'__labSbMenu')~=menu then
  rawset(_G,'__labSbMenu',menu)
  rawset(_G,'__labSbBound',nil)
  rawset(_G,'__labSbLabel',nil)
  rawset(_G,'__labSbTick',0)
  -- 菜单重建 = 引擎按自己的默认值重读了一遍画质：要再补一次。
  rawset(_G,'__labGfxSigT',nil)         -- 下一次大厅 tick 重新应用画质/平滑
  rawset(_G,'__labDshaTicks',0)
 end
 -- The mounted PC root owns its system buttons. Scanning the hidden phone tree can
 -- match a different StoreButton underneath it and rewrite that label every tick.
 local desktop=rawget(_G,'__labMw22Ui')
 if desktop and desktop.state=='active' and desktop.menu==menu and desktop.root then return end
 local tick=(rawget(_G,'__labSbTick') or 0)+1
 rawset(_G,'__labSbTick',tick)
 local bound=rawget(_G,'__labSbBound')
 if bound then
  -- 引擎自己会把这个按钮的文字改回去（看到的是个计数），所以每拍用缓存引用再写一次；
  -- 不重新走树（那才是贵的部分），菜单一换就把缓存丢掉。
  local l=rawget(_G,'__labSbLabel')
  if l then pcall(l.setText,l,'选项') end
  if (tick%20)~=0 then return end
  -- 每 20 拍（约 12 s）复查一次绑定还在不在：一次 getParent 就够。
  -- 旧版这里把 200+ 节点的整棵树重走一遍（约 600 次 pcall），只为发现「按钮被引擎重建了」。
  local okp,par=pcall(bound.getParent,bound)
  if okp and par~=nil then return end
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
    -- 经全局注册入口打开高级选项，原生大厅重建后仍指向同一个处理函数。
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
 -- BR owns a generation-checked menu callback in tickBrStart. Never start it synchronously here.
 if type(ms0)=='table' and ms0.phase=='startPending' and ms0.mode~='br' then
  if (os.time()-(ms0.pendingAt or 0))<1 then return 'local-play:waiting-party' end
  rawset(_G,'ProjectWZMMatchDifficulty',ms0.difficulty)
  local _plan=nil
  local assign=rawget(_G,'ProjectWZMBotAssign')
  if type(assign)=='function' then local okp,rr=pcall(assign,ms0.botFriendly,ms0.botEnemy) if okp then _plan=rr end end
  ms0.phase='loading'
  ms0.started=true
  ms0.botsFixed=nil
  local ok,err=pcall(MP_COMMON.StartPrivateMatch,0)
  -- 起图失败立刻回 idle：否则 phase 停在 loading，按钮在兜底超时前不响应；
  -- 兜底超时又会把正在加载的一局重置成 idle，形成「点两次开两局」。
  if not ok or err==false then ms0.phase='idle' ms0.startedAt=nil ms0.started=nil ok=false end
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
 -- 经典地图安装/删除：页面只置标记，泵把 'labominstall:<ref>' 交回桥（remove:<ref> 表示删除）。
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
   if s.failure and s.failure~='' then lab.persistenceProbe=lab.persistenceProbe..';'..s.failure end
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
   local okIn,inGame=pcall(pcArg.inGame,rawget(_G,'CONDITIONS'))
   if not okIn then inGame=false end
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
 __labHookTick()
 rawset(_G,'__labPumpCount',(rawget(_G,'__labPumpCount') or 0)+1)
 -- A stalled UI timer needs one tick, including pumps returning a message. Running it twice
 -- advances hosting and empty-menu recovery twice during the same frame.
 local beat=rawget(_G,'__labBeatCount') or 0
 local previous=rawget(_G,'__labLastPumpBeat')
 rawset(_G,'__labLastPumpBeat',beat)
 if previous==nil or previous==beat then labTick() end
 local result=Lab.tick.due() or Lab.queue.drain()
 if result then return result end
 Lab.once.runAll()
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
