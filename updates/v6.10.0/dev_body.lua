-- boot_core.lua —— core 层：一次性安装 / 待办队列 / 原生函数缓存 / 单一日志出口 / 设置序列化缓存。
--
-- 为什么在最前面：BOOT_PARTS 的第一段。整段引导体是**同一个 chunk**（一个 loadstring、
-- 没有 require），Lab 是 chunk 级 local，后面每一段的 Lab.xxx 都解析到这里的声明。
-- 所以 boot_gate 里原来那句 local Lab 必须删掉：同名的第二个 local 会把这张表遮成 nil。
--
-- 三条硬约束（改这里之前先读 docs/PITFALLS.md 16 / 21）：
--  1. 一次安装里抛的错必须继续抛到 __labPump 的 xpcall：core 层一律不写 pcall，不吞错。
--  2. 跨「同一 VM 里重推源码」的幂等状态放在 _G 下的一张表（__labCore）里。桥在引导期
--     每 300~600 ms 重调一次引导体，旧版靠 IIFE 把安装块整个重跑一遍；这里只跑一次。
--  3. 引擎表（Engine / Dvar / Lobby …）是启动过程中逐步填充的：Lab.fn 只缓存**命中**，
--     并且在命中时用 rawget 复核一眼 —— 安装块把原生槽替换掉以后缓存自动失效，
--     否则包裹过的 Engine/Dvar 会被缓存的旧函数盖回去。

local Lab
do
 local G=_G
 -- 同一 VM 内的幂等状态：一次安装的结果、未就绪的安装点、原生函数缓存、待办队列、日志缓存。
 -- 放 _G 下而不是 module 级变量：chunk 重推会重新执行这段代码，module 级变量会被清空。
  local st=rawget(G,'__labCore')
  if type(st)~='table' then
  st={done={},pending={},pendingN=0,order={},frame={},
      fnset=setmetatable({},{__mode='k'}),
      items={},head=1,tail=0,sources={},srcOrder={},
      tasks={},taskOrder={},cache={}}
  rawset(G,'__labCore',st)
 end
 local core={}
 -- 每拍一次 GetStackTop 的共享 pcall 目标：存成 chunk 级函数，热路径不再新建闭包。
 local function stackTop(fm,root)
  return fm.GetStackTop(fm.GetFlowManager(root))
 end
 Lab=core

 -- ===== 1. 一次性安装 =====
 -- 约定：安装体返回以 "waiting" 开头的字符串 = 环境还没就绪（引导体里原有的大量
 -- "waiting-xxx" 返回值就是这套语义），保持 pending，由 Lab.once.runAll() 每拍重试一次；
 -- 其它返回值（含 nil）视为完成，结果（含 nil）缓存住，同一 VM 里重复调用直接返回它。
 -- 硬约束：块体里任何「还没好、下拍再来」的分支都必须返回 waiting*。返回普通失败描述
 -- （例如 "No ..."）会被当成装完了 —— 迁到 once 之前这些块每次 VM 重推都会重跑，现在只有一次。
 local function waiting(v)
  return type(v)=='string' and v:lower():find('^waiting')~=nil
 end
 local function onceCall(_,key,fn)
  local slot=st.done[key]
  if slot then return slot[1] end
  local v=fn()
  if waiting(v) then
   if st.pending[key]==nil then st.order[#st.order+1]=key st.pendingN=st.pendingN+1 end
   st.pending[key]=fn
  else
   -- 之前 pending、这次直接装好了（重推时走的那条路）：计数要跟着收，否则 runAll 永远不空转停止。
   if st.pending[key]~=nil then st.pending[key]=nil st.pendingN=st.pendingN-1 end
   st.done[key]={v}
  end
  return v
 end
 local once=setmetatable({},{__call=onceCall})
 -- 每拍重试仍然没就绪的安装点。错误不拦：让 __labPump 的 xpcall 接住。
 once.runAll=function()
  -- 全部装完以后这张表是空的：稳态泵里一次哈希都不查（原来 12 项 × 3 次查表）。
  if st.pendingN==0 then return end
  local order=st.order
  for i=1,#order do
   local key=order[i]
   if st.done[key]==nil then
    local fn=st.pending[key]
    if fn then
     local v=fn()
     if not waiting(v) then st.done[key]={v} st.pending[key]=nil st.pendingN=st.pendingN-1 end
    end
   end
  end
 end
 core.once=once

 -- ===== 2. 待办队列 =====
 -- push(kind,payload) 立刻按 kind 格式化成最终字符串（格式表在下面，与改造前逐字一致），
 -- drain() 一次只取一条，取空时问一遍注册过的 source。泵一拍只带回一条字符串，
 -- 所以顺序 = push 顺序 = 改造前 if 链的检查顺序。
 local fmt={}
 local queue={}
 queue.push=function(kind,payload)
  local f=fmt[kind]
  local text
  if f then text=f(payload)
  elseif payload==nil then text=kind..':'
  else text=kind..':'..tostring(payload) end
  st.tail=st.tail+1
  st.items[st.tail]=text
 end
 queue.source=function(name,fn)
  if st.sources[name]==nil then st.srcOrder[#st.srcOrder+1]=name end
  st.sources[name]=fn
 end
 queue.drain=function()
  if st.head>st.tail then
   local order=st.srcOrder
   local fired=false
   for i=1,#order do
    local fn=st.sources[order[i]]
    if fn and fn() then fired=true break end
   end
   if not fired then return nil end
   if st.head>st.tail then return nil end
  end
  local text=st.items[st.head]
  st.items[st.head]=nil
  st.head=st.head+1
  -- 取空就回到起点：items 不会在长时间运行里一直长大（key 是连续整数）。
  if st.head>st.tail then st.head=1 st.tail=0 end
  return text
 end
 core.queue=queue

 -- ===== 3. 原生函数缓存 =====
 -- 引擎表按「哈希名前缀」取函数（老代码到处是 for k,v in pairs(t) 线性扫）。
 -- 只缓存命中；命中时 rawget 复核 key 仍指向同一个值，安装块替换过就重新扫。
 core.fn=function(t,hash)
  if type(t)~='table' then return nil end
  local byT=st.fnset[t]
  if not byT then byT={} st.fnset[t]=byT end
  local hit=byT[hash]
  if hit then
   if rawget(t,hit[1])==hit[2] then return hit[2] end
   byT[hash]=nil
  end
  for k,v in pairs(t) do
   if tostring(k):find(hash,1,true) then byT[hash]={k,v} return v end
  end
  return nil
 end

 -- ===== 4. 单一日志出口 =====
 -- 泵把 __labLastErr 带回 state.json 的 r（格式 'ui:<text>'）。原来六处手拼字符串，
 -- 现在统一走 Lab.log(kind,obj)：obj==nil 时只发 kind（老的 'equip-drain-missing' 没有冒号）。
 core.log=function(kind,obj)
  local text=(obj==nil) and kind or (kind..':'..tostring(obj))
  rawset(G,'__labLastErr',text)
  return text
 end

 -- ===== 4b. 玩家名规范化 =====
 -- 启动页、高级设置页和启动注入都走这一条；去掉控制字符与 ^ " \，保留中文等 UTF-8，
 -- 按码点最多 16 个。与 src/js/player_name.js / resource_manager.js 的规则一致。
 core.cleanName=function(v)
  local s=(type(v)=='string' and v) or ''
  -- 纯函数：PC hub 每拍都用同一个名字问；命中上次输入直接返回，不再逐字节扫描或建临时表。
  if s==core._cnVal then return core._cnOut end
  local count,last=0,0
  for i=1,#s do
   local c=s:byte(i)
   if c>=32 and c~=127 and c~=94 and c~=34 and c~=92 then
    if c>=0xC0 then
     if count>=16 then break end
     count=count+1
    elseif c<128 then
     if count>=16 then break end
     count=count+1
    end
    last=i
   end
  end
  local out=''
  if last>0 then
   out=s:sub(1,last)
   -- 只保留原实现的合法字节：控制字符/引号/尖号/反斜杠剔除，UTF-8 续字节不计数也不丢。
   if out:find('[%z\1-\31\127"^\\]') then out=out:gsub('[%z\1-\31\127"^\\]','') end
   if out~='' and (out:byte(1)==32 or out:byte(#out)==32) then out=out:match('^ *(.-) *$') or '' end
  end
  core._cnVal=s core._cnOut=out
  return out
 end

 -- ===== 5. 脏标记缓存 =====
 -- 设置 JSON 只在页面置脏（lab.pendingSettings）时重建；同一代里重复取命中缓存。
 core.cache={
  get=function(key,build)
   local slot=st.cache[key]
   if slot and not slot.dirty then return slot.v end
   local v=build()
   st.cache[key]={v=v}
   return v
  end,
  mark=function(key)
   local slot=st.cache[key]
   if slot then slot.dirty=true end
  end,
 }

 -- ===== 6. 每拍到期事项 =====
 -- 开局状态机 / ProjectWZMMatchTick 这类「泵里必须按顺序问一遍」的东西按名字登记，
 -- due() 返回第一个非 nil 的结果。按名字登记（不是追加）是为了 chunk 重推时换成新闭包
 -- 而不重复执行。
 local tick={}
 tick.add=function(name,fn)
  if st.tasks[name]==nil then st.taskOrder[#st.taskOrder+1]=name end
  st.tasks[name]=fn
 end
 tick.due=function()
  local order=st.taskOrder
  for i=1,#order do
   local fn=st.tasks[order[i]]
   if fn then
    local r=fn()
    if r~=nil then return r end
   end
  end
  return nil
 end
  core.tick=tick

  -- ===== 7. 一拍一次的栈顶 =====
  -- LobbyTick / 大厅绑定 / PC hub 在同一次泵执行里各问一遍 GetFlowManager+GetStackTop。
  -- 三次都在同一个同步执行段里，中间没有让引擎跑事件循环的点，栈不可能变；缓存到泵结束。
  -- frame() 由 labPump 在开头清空（boot 直调 labHookTick 时缓存本来就是空的）。
  -- 这里的 pcall 与改造前泵里那句同义：ok=false 表示引擎还没就绪，原样交给调用方判断，
  -- 不吞错（真正的异常照样向上抛到 __labPump 的 xpcall）。
  core.frame=function()
   local f=st.frame
   if f then f.ok=nil f.top=nil else st.frame={} end
  end
  core.top=function()
   local f=st.frame
   local hit=f.top
   if hit~=nil then return f.ok,hit end
   local lui=rawget(G,'LUI')
   local fm=type(lui)=='table' and lui.FlowManager or nil
   local ok=false
   if type(fm)=='table' and type(fm.GetFlowManager)=='function' and type(fm.GetStackTop)=='function' then
    ok=true
   end
   local top=nil
   if ok then ok,top=pcall(stackTop,fm,lui.primaryRoot) end
   f.ok=ok
   f.top=top or false
   return ok,top
  end

  -- ===== 消息格式（泵协议）=====
 -- 改这里等于改桥的协议：字符串必须与改造前逐字一致（含冒号位置与 JSON 片段）。
 fmt['player-name']=function(p) return 'player-name:'..tostring(p) end
 fmt['gyro-cfg']=function(p) return 'gyro-cfg:'..string.format('{"smooth":%d,"amt":4.0}',p) end
 fmt['sensor-hz']=function(p) return 'sensor-hz:'..tostring(p) end
 fmt['render-pct']=function(p) return 'render-pct:'..tostring(p) end
 fmt['export-logs']=function() return 'export-logs:' end
 fmt['local-texture-quality']=function(p) return 'local-texture-quality:'..p end
 fmt['verdansk-gate']=function(p) return 'verdansk-gate:'..p end
 fmt['labominstall']=function(p) return 'labominstall:'..tostring(p) end
 fmt['persistence-probe']=function(p) return 'persistence-probe:'..p end
 -- 配装序列化在 boot_equip 的 store.drain 里（'equipment-save:[…]' 已成形），队列只做转发。
 fmt['equipment-save']=function(p) return p end

 -- 设置 JSON：原文从 boot_pump 搬过来，只把 lab 的取法换成 rawget（boot_core 在 chunk
 -- 最前面，拿不到后面分段声明的 local）。输出必须与改造前逐字节一致。
 local function jsonQuote(s)
  return '"'..tostring(s or ''):gsub('[%z\1-\31\\"]',function(c) return string.format('\\u%04x',string.byte(c)) end)..'"'
 end
 local function settingsJson()
  local lab=rawget(G,'ProjectWZMLocalCustomization')
  local js=jsonQuote
  local counts={}
  for k,v in pairs(lab.brCounts or {}) do
   if type(v)=='number' then counts[#counts+1]=js(tostring(k))..':'..math.floor(v) end
  end
  local g=lab.rendererOptions or {}
  local gp={}
  local bd=tonumber(lab.brDifficulty) or 0
  -- 设置页写的是老外那套 DISPLAY/IMAGE/DETAIL 的键（不止原来的八个），
  -- 不再逐项点名：rendererOptions 里的数值都存，收哪些由桥的 GFX 白名单决定。
  for k,vv in pairs(g) do
   if type(vv)=='number' and vv==vv and math.abs(vv)<=1e6 then
    gp[#gp+1]=js(tostring(k))..':'..string.format('%.4g',vv)
   end
  end
  local parts={
   '"mode":'..js(lab.gameMode or 'br'),
   '"tab":'..js(lab.pageTab or 'basic'),
   '"map":'..js(lab.selectedMap),
   '"mpMode":'..js(lab.mpMode),
   '"squad":'..(tonumber(lab.squadSize) or 2),
   '"difficulty":'..(tonumber(lab.botDifficulty) or 0)..(bd~=0 and (',"brDifficulty":'..bd) or ''),
   '"thirdPerson":'..(lab.thirdPerson and 'true' or 'false'),
   '"thread":'..(tonumber(lab.threadOpt) or 0),
   '"friendly":'..(tonumber(lab.friendlyBots) or tonumber(rawget(G,'ProjectWZMFriendlyBots')) or 5),
   '"enemy":'..(tonumber(lab.enemyBots) or tonumber(rawget(G,'ProjectWZMEnemyBots')) or 6),
   '"counts":{'..table.concat(counts,',')..'}',
   '"gfx":{'..table.concat(gp,',')..'}',
   '"rules":'..(function()
     local r=lab.matchRules or {}
     return '{"score":'..(tonumber(r.score) or 0)..',"minutes":'..(tonumber(r.minutes) or 20)
       ..',"start":'..(tonumber(r.start) or 5)..',"spawn":'..(tonumber(r.spawn) or 2)
       ..',"lastStand":'..(tonumber(r.lastStand) or 1)..',"armor":'..(tonumber(r.armor) or 1)
       ..',"radar":'..(tonumber(r.radar) or 1)..'}'
    end)(),
   '"combat":'..(function()
     local c=lab.combat or {}
     return '{"god":'..(tonumber(c.god) or 0)..',"dmg":'..(tonumber(c.dmg) or 1)
       ..',"fire":'..(tonumber(c.fire) or 1)..',"move":'..(tonumber(c.move) or 1)
       ..',"ammo":'..(tonumber(c.ammo) or 0)..',"recoil":'..(tonumber(c.recoil) or 0)..(tonumber(c.freezeBots)==1 and ',"freezeBots":1' or '')..'}'
    end)(),
  }
  return '{'..table.concat(parts,',')..'}'
 end
 fmt['settings-save']=function() return 'settings-save:'..core.cache.get('settings',settingsJson) end
end
-- 只有「引导已完成 且 泵真的还在」才短路。旧版只看 __labBoot310：回大厅时引擎新建 UI VM，
-- persistence 把 __labBoot310 恢复回来、但函数不会恢复（泵是 nil），于是这里 return nil()
-- → "attempt to call a nil value" → 桥判成 VM 重建 → 进程 SIGABRT。这是回大厅闪退的真因。
local __p=rawget(_G,'__labPump')
if rawget(_G,'__labBoot310') and type(__p)=='function' then return __p() end

-- [lobbykeep] otherwzm 202612170057 gfx:6069-6126：对局结束的 guest 点“返回大厅”走 stop=true
-- 的 Engine leave（把双方 party 都退掉），所以每局结束房间都没了。guest 在 matchOver 后不离开，
-- 等 host 的返回（host 的 leave stop=false 不动 party）；20s 仍没结束才用原 leave 兜底。
-- 这个钩子必须在 in-match 的最小泵里也能跑（boot_pump 不会在该 VM 执行），所以定义在 gate 里。
do
 local lkWrapped,lkOrig,lkWaitAt,lkDone=false,nil,nil,false
 local function lkInGame()
  local v=false
  pcall(function() v=CONDITIONS.InGame() and true or false end)
  return v
 end
 local function lkMatchOver()
  local v=false
  pcall(function() v=DataSources.inGame.MP.match.matchOver:GetValue(0)==true end)
  return v
 end
 local function lkHumans()
  local n=0
  pcall(function()
   local c=tonumber(Lobby.GetCurrentNumLobbyMembers(0)) or 0
   for i=0,math.min(c,18)-1 do
    local x=tonumber(LUI.DataSourceInGlobalModel.new('alwaysLoaded.activeParty.members.'..i..'.xuid'):GetValue(0)) or 0
    if x>4294967296 then n=n+1 end
   end
  end)
  return n
 end
local function lkGuest()
  local rf=rawget(_G,'ProjectWZMLanRole')
  if type(rf)=='function' then
   local ok,r=pcall(rf)
   if ok and (r=='host' or r=='guest' or r=='solo') then return r=='guest' end
  end
  if lkHumans()<=1 then return false end
  local isHost=rawget(_G,'ProjectWZMLanHosting')==true
  local ls=rawget(_G,'ProjectWZMLanState')
  if type(ls)=='table' and (ls.hosting==true or ls.hosting==1) then isHost=true end
  if not isHost then
   local ok,h=pcall(function() return Lobby.AreWePrivatePartyHost() and true or false end)
   if ok and h then isHost=true end
  end
  return not isHost
end
 local function lkShouldWait(stop)
  return stop==true and not lkDone and lkInGame() and lkMatchOver() and lkGuest()
 end
 local function lkInstall()
  if lkWrapped then return end
  local E=rawget(_G,'Engine')
  if type(E)~='table' then return end
  local key,orig=nil,nil
  for k,v in pairs(E) do if tostring(k):find('f0a98e9884853762',1,true) then key,orig=k,v break end end
  if not key or type(orig)~='function' then return end
  lkOrig=orig
  rawset(E,key,function(stop,why,...)
   if lkShouldWait(stop) then
    if not lkWaitAt then
     lkWaitAt=os.time()
     Lab.log('lan-leave','guest waits for host after match')
    end
    return
   end
   return orig(stop,why,...)
  end)
  lkWrapped=true
  Lab.log('lan-leave','leave wrapper installed')
 end

-- [lan-guards] otherwzm 202612170057 gfx:3095-3118：加入别人的线上 lobby 后引擎又把
-- FenceGroups.MainMenuMobile 挂回来（一直卡“Signing into online platform”）；partyUI 的
-- root dirty 还会被自动导航卡住，主菜单每帧重建（闪屏 ~8fps，用户现场“一直重载大厅”）。
-- 两条都只在主菜单已经在栈上后做：清 fence 一次，partyUIRoot 连续 3 拍仍 dirty 就清。static 老外源码；
-- 本机是否成立仍看现场。状态是 chunk 局部量，换 UI VM 自然重置。
local lanGuardDirty=0
Lab.lanGuardTick=function(top)
 local fg=rawget(_G,'FenceGroups')
 if type(fg)=='table' then
  if rawget(fg,'MainMenuMobile')~=nil then
   rawset(fg,'MainMenuMobile',nil)
   Lab.log('lan-guard','main-menu boot fences cleared after join')
  end
  if getmetatable(fg)==nil then
   setmetatable(fg,{__newindex=function(t,k,v)
    if k=='MainMenuMobile' then return end
    rawset(t,k,v)
   end})
  end
 end
 local fm=LUI.FlowManager and LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
 if not fm then return end
 if fm.isPartyUIRootDirty and not fm.isGameModeUIRootDirty and rawget(_G,'PartyUIRoot') then
  local root=nil
  pcall(function() root=LUI.DataSourceInGlobalModel.new('frontEnd.lobby.partyUIRoot'):GetValue(0) end)
  local onMain=false
  for _,mi in ipairs(fm.menuInfoStack or {}) do if mi.name=='MainMenuMobile' then onMain=true end end
  if root==PartyUIRoot.MAIN_MENU and onMain then
   lanGuardDirty=lanGuardDirty+1
   if lanGuardDirty>=3 then
    fm.isPartyUIRootDirty=false
    lanGuardDirty=0
    Lab.log('lan-guard','party UI root dirty cleared after join')
   end
  else lanGuardDirty=0 end
 else lanGuardDirty=0 end
end Lab.lobbyKeepTick=function()
  lkInstall()
  if lkWaitAt then
   if not lkInGame() or not lkMatchOver() then
    lkWaitAt=nil
   elseif os.time()-lkWaitAt>=20 then
    lkWaitAt=nil
    lkDone=true
    Lab.log('lan-leave','host did not end match in 20s; original leave')
    if lkOrig then
     local ok,e=pcall(lkOrig,true,'StopServerAndLeave')
     if not ok then Lab.log('lan-leave','stop leave err: '..tostring(e):sub(1,100)) end
    end
   end
  end
 end
end
-- [lan-room] 自绘局域网房间 overlay 的监督器（挂在 MainMenuMobile.menu 上）。
-- 为什么不 RequestAddMenu：旧版试过 labroompage 页——栈顶变了但屏幕仍是原大厅（timer 里换页
-- 不会让 FlowManager 完成实际切换），还在按返回/切换后残留。overlay 是 MainMenu 的最后一个
-- 子元素，覆盖原生内容，top.name 仍是 MainMenuMobile → ProjectWZMMatchTick / lanGuardTick
-- 都继续正常跑；原生「配装」tab3 也还能正常压在它上面。
-- 只读 party DataSource / 已观测到 ProjectWZMLanState 字段；没有 native 写，不重建任何菜单。
local lanRoomLastCheck,lanRoomSeenAt,lanRoomSeenSig,lanRoomOpenAt=-1,0,'',0
-- 角色以 activeParty 的 memberIndex 0 / isMyPlayer 为准（otherwzm gfx.txt lobbyRole）：
-- ProjectWZMLanHosting 在换 UI VM 后会掉，lanCanRespond 又可能在 join 后短暂还是 1；
-- 只看这两个标志时，房主可能被盖成 guest 房间、guest 可能被盖成 host 房间。
-- activeParty 的 DataSource 句柄只跟 UI VM 的全局模型绑定：按 (成员,字段) 复用句柄，
-- 不再每拍为 19 个成员重新拼名字并 new 对象；模型表换了就整批作废。
local rosterModel, rosterHandles = nil, nil
local rosterAt, rosterN, rosterSeatHost = -1, 0, nil
local function rosterMember(i, field)
 local M = LUI.DataSourceInGlobalModel
 if type(M) ~= 'table' or type(M.new) ~= 'function' then return nil end
 if M ~= rosterModel then rosterModel, rosterHandles = M, {} end
 local k = i .. ':' .. field
 local h = rosterHandles[k]
 if h == nil then
  local ok, v = pcall(M.new, 'alwaysLoaded.activeParty.members.' .. i .. '.' .. field)
  if not ok or v == nil then return nil end   -- 未就绪不记失败，等下一拍重试
  h = v
  rosterHandles[k] = h
 end
 return h
end
local function rosterGet(i, field)
 local h = rosterMember(i, field)
 if h == nil then return nil end
 local ok, v = pcall(h.GetValue, h, 0)
 if ok then return v end
 rosterHandles[i .. ':' .. field] = nil   -- 旧句柄失效：下次重建，不能永久负缓存
 return nil
end
local function lanRoomRosterRaw()
 local n,seatHost=0,nil
 local c=tonumber(Lobby.GetCurrentNumLobbyMembers(0)) or 0
 for i=0,math.min(c,18)-1 do
  local x=tonumber(rosterGet(i,'xuid')) or 0
  if x>4294967296 then
   n=n+1
   if seatHost==nil then
    local idx=tonumber(rosterGet(i,'memberIndex'))
    if idx==0 then
     local mine=rosterGet(i,'isMyPlayer')
     if mine==true or mine==1 then seatHost=true
     elseif mine==false or mine==0 then seatHost=false end
    end
   end
  end
 end
 return n,seatHost
end
local function lanRoomRosterNow()
 local ok,n,seatHost=pcall(lanRoomRosterRaw)
 if not ok then return 0,nil end
 return n,seatHost
end
-- gate / lobbykeep / sidekeep / room tick 会在同一秒内重复问 role。成员扫描最多 19 人 ×
-- 3 次 DataSource 读，按秒缓存；start/create 的安全判定用 lanRoomRole(true) fresh 读。
local function lanRoomRoster()
 local now=os.time()
 if now==rosterAt then return rosterN,rosterSeatHost end
 local n,seatHost=lanRoomRosterNow()
 rosterAt,rosterN,rosterSeatHost=now,n,seatHost
 return n,seatHost
end
local function lanRoomHostFlag()
 local ph=rawget(_G,'ProjectWZMLanHosting')
 if ph==true then return true end
 if ph==false then return false end
 local st=rawget(_G,'ProjectWZMLanState')
 if type(st)=='table' and (st.hosting==true or st.hosting==1) then return true end
 local h=false
 pcall(function() h=Lobby.AreWePrivatePartyHost and Lobby.AreWePrivatePartyHost() or false end)
 return h==true
end
local function lanRoomRole(fresh)
 local n,seatHost
 if fresh then n,seatHost=lanRoomRosterNow() else n,seatHost=lanRoomRoster() end
 local host
 if n>1 and seatHost~=nil then host=seatHost else host=lanRoomHostFlag() end
 if host then return 'host',n end
 if n>1 then return 'guest',n end
 return 'solo',n
end
rawset(_G,'ProjectWZMLanRole',lanRoomRole)
local function lanRoomShow(ov,on) if ov then pcall(function() ov:SetVisible(on and true or false) end) end end
Lab.lanRoomTick=function(top)
 local nm=top and top.name
 if not top or (nm~='MainMenuMobile' and nm~='labmodeselect') or not top.menu or top.opening then return end
 pcall(Lab.lanGuardTick,top)
 local lab=rawget(_G,'ProjectWZMLocalCustomization')
 if type(lab)~='table' then return end
 local now=os.time()
 if lanRoomLastCheck==now then return end
 lanRoomLastCheck=now
local menu=top.menu
 local roleName,n=lanRoomRole()
local joinAt=tonumber(lab.lanRoomJoinAt) or 0
local pending=joinAt>0 and (now-joinAt)<30
if n>1 and pending then lab.lanRoomJoinAt=nil pending=false end
-- 只有 guest（含刚点加入、尚未见第二个人的 pending）才盖自绘房间；房主回普通
-- 主菜单，才能继续用「选择模式」选图/换玩法。房主自己也有一条开局路径。
 local eligible=(roleName=='guest') or (roleName=='solo' and pending)
 local ms=rawget(_G,'ProjectWZMMatchStart')
 local idle=(type(ms)=='table' and ms.phase=='idle')
 local ov=menu.__labRoomUI
 if ov then
  if not idle then
   menu.__labRoomUI=nil
   if nm=='labmodeselect' then menu.__labRoomHiddenUI=ov lanRoomShow(ov,false)
   else pcall(function() ov:RemoveFromParent() end) end
   return
  end
  if lab.lanRoomDismissed then
   if eligible then
    local rf=ov.__labRoomRefresh
    if type(rf)=='function' then pcall(rf) end
    return
   end
   menu.__labRoomUI=nil
   if nm=='labmodeselect' then menu.__labRoomHiddenUI=ov lanRoomShow(ov,false)
   else pcall(function() ov:RemoveFromParent() end) end
   lab.lanRoomDismissed=false
   return
  end
  if not eligible then
   menu.__labRoomUI=nil
   if nm=='labmodeselect' then menu.__labRoomHiddenUI=ov lanRoomShow(ov,false)
   else pcall(function() ov:RemoveFromParent() end) end
   return
  end
  local rf=ov.__labRoomRefresh
  if type(rf)=='function' then pcall(rf) end
  return
 end
 if not eligible then
  if lab.lanRoomDismissed then lab.lanRoomDismissed=false end
  lanRoomSeenSig=''
  return
 end
if lab.lanRoomDismissed or not idle then return end
if nm=='MainMenuMobile' and not lab.mapChoiceButton then return end
 local sigRole=(roleName=='solo' and pending) and 'joining' or roleName
 local sig=sigRole..'|'..tostring(n)
if sig~=lanRoomSeenSig then lanRoomSeenSig=sig lanRoomSeenAt=now return end
 if now-lanRoomSeenAt<1 or now-lanRoomOpenAt<2 then return end
 lanRoomOpenAt=now
 -- labmodeselect 在 build 里就预建了隐藏的 room 层（M.buildRoom）。
 -- 引擎的触摸树在菜单 build 时定型：事后 addElement 的 UIElement 里按钮看得到但收不到
 -- button_action（设置为 overlay 后已实测点「配装」无反应）。预建后只需 SetVisible(true)。
 local pre=menu.__labRoomHiddenUI
 if pre then
  menu.__labRoomHiddenUI=nil
  lanRoomShow(pre,true)
  menu.__labRoomUI=pre
  local rf=pre.__labRoomRefresh
  if type(rf)=='function' then pcall(rf) end
  return
 end
 local mod=nil
 pcall(function() mod=Lab.pageModule() end)
 if type(mod)~='table' or type(mod.buildRoom)~='function' then return end
 local ok,ovl=pcall(mod.buildRoom,menu)
 if ok and ovl then menu.__labRoomUI=ovl
 else rawset(_G,'ProjectWZMPageError','lanroom-build:'..tostring(ovl)) end
end
-- Lab 的声明在 boot_core.lua（BOOT_PARTS 第一位、chunk 最前面）。这里不能再写
-- local Lab：chunk 级同名 local 会把 core 那张表遮成 nil，后面所有 Lab.xxx 全部失效
-- （历史上这个前向声明必须放在 chunk 顶层，否则 Lab={} 会被 LUI 环境当成创建全局而抛错）。
-- 上次点「选择模式」的结果：引导体第一拍就把它返回出去，探针块会写进 labpump.txt。
do local c=rawget(_G,'__labClickLog')
 if c~=nil then rawset(_G,'__labClickLog',nil) return 'clicklog:'..tostring(c) end end
-- 局内 UI VM 重建：FrontEndScene 是前台专用库，局内没有；旧逻辑会永远停在
-- waiting-ui-libraries:FrontEndScene（真机日志：match-start 后 9 s pump-lost，再也没恢复，
-- 之后引擎受控退出）。用 CONDITIONS.InGame 证明在局内时不再等前台库，也不重跑大厅引导
-- （那段会直接调 FrontEndScene），只装一个最小泵让桥不再判丢。
do
 local C=rawget(_G,'CONDITIONS')
 -- 权威判断是 CONDITIONS.InGame()：桥持久化的 __labInMatch 只增不减，回大厅后会把新 VM 误判成
 -- 局内 → 装最小泵（只留 HUD）、不恢复大厅页面（真机：退局回大厅后模式按钮不生效、人物不显示，
 -- 直到下一次引擎重建 VM 才恢复）。InGame() 可调用时以它为准，true/false 两个方向都覆盖。
 local inMatch=(rawget(_G,'__labInMatch')==1)
 if type(C)=='table' and type(C.InGame)=='function' then
  local ok,v=pcall(C.InGame)
  if ok then inMatch=v end
 end
if inMatch and rawget(_G,'FrontEndScene')==nil then
  local function hudWanted()
   local v=tonumber(rawget(_G,'ProjectWZMHudConsole'))
   if v~=nil then return v==1 end
   local ss=rawget(_G,'ProjectWZMSavedSettings')
   local g=type(ss)=='table' and ss.gfx
   return type(g)=='table' and tonumber(g.i_hud_style)==1
  end
  local function hudTick()
   local L=rawget(_G,'LUI')
   local HM=type(L)=='table' and L.HudManager or nil
   local function noteOnce(k,v)
    if rawget(_G,'__labHudState')~=k then rawset(_G,'__labHudState',k) rawset(_G,'__labHudNote',v) end
   end
   if type(HM)~='table' or type(HM.CreateHud)~='function' then noteOnce('no-hm','no-hm') return end
   local want=hudWanted()
   if not want then noteOnce('w0','w=0') return end
   if not rawget(HM,'_labCreate') then
    local orig=HM.CreateHud
    rawset(HM,'_labCreate',orig)
    HM.CreateHud=function(...)
     local C=rawget(_G,'CONDITIONS')
     if type(C)~='table' or type(C.IsTouchEnabled)~='function' then return orig(...) end
     local t=C.IsTouchEnabled
     C.IsTouchEnabled=function() return false end
     local r={pcall(orig,...)}
     C.IsTouchEnabled=t
     if not r[1] then return orig(...) end
     return r[2],r[3]
    end
   end
   local ok,hm=pcall(HM.GetInstance)
   hm=ok and hm or nil
   local h=hm and (hm.activeHud or hm.activeHUD)
   local hid=h and tostring(h.id) or ''
   if hid~='' then noteOnce('id:'..hid,'w=1;id='..hid) end
   if hid=='MobileVirtualGamepad' and not rawget(_G,'__labHudRebuilt') then
    rawset(_G,'__labHudRebuilt',true)
    pcall(function() hm:CloseHud() hm:CreateHud() end)
   end
  end
  if type(rawget(_G,'__labPump'))~='function' then
   rawset(_G,'__labPump',function()
    pcall(hudTick)
    if type(Lab.lobbyKeepTick)=='function' then pcall(Lab.lobbyKeepTick) end
    local n=rawget(_G,'__labHudNote')
    if n~=nil then rawset(_G,'__labHudNote',nil) return 'hud:'..tostring(n) end
    return nil
   end)
  end
  rawset(_G,'__labInMatchBoot',(rawget(_G,'__labInMatchBoot') or 0)+1)
  return 'boot-ok:in-match'
end
end
-- 4.2: 本块只在引导阶段执行；引导完成后 __labPump 接管，主体不再重跑。
-- 就绪判断放最前面：UI VM 建好得比 UI 库早，库没齐时这一拍只花 5 次 rawget，
-- 不再每次重跑整段引导体（真机上重跑一次 60~80 ms）。
do
  local B=rawget(_G,'MenuBuilder') local O=rawget(_G,'OPERATOR')
  local P=rawget(_G,'PLAYER_DATA') local L=rawget(_G,'LUI')
  local missing
  if type(B)~='table' or type(B.BuildRegisteredType)~='function' then missing='MenuBuilder.BuildRegisteredType' end
  if not missing and (type(O)~='table' or type(O.GetAllOperatorsDataTable)~='function') then missing='OPERATOR.GetAllOperatorsDataTable' end
  if not missing and (type(P)~='table' or P.IO==nil) then missing='PLAYER_DATA.IO' end
  if not missing and rawget(_G,'FrontEndScene')==nil then missing='FrontEndScene' end
  if not missing and (type(L)~='table' or L.primaryRoot==nil) then missing='LUI.primaryRoot' end
 if missing then return 'waiting-ui-libraries:'..missing end
end
-- 回大厅等引擎重建前端时，桥会每 300~600 ms 重调一次引导体；初始化早已完成，只差
-- ensureLobby 下一次返回 map-choice-ready。走下面的短路径，不重跑整段引导（实测每次 60~110 ms）。
do
 local probe=rawget(_G,'__labLobbyProbe')
 if type(probe)=='function' then
  local r=probe()
  if r~=nil then return r end
 end
end
Lab.once('local-autofire', function()
-- d23: 断网时原版会弹 "无网络/连接失败" 弹窗挡住主菜单，这里拦掉这几个。
do
 local FM=LUI and LUI.FlowManager
 if FM then
  local blocked={popup_offline_connecting=true,popup_connecting_error=true,
   popup_connection_lost=true,mlg_error_no_rules_available_offline=true,
   popuppatchingerror=true,popup_getting_data_error=true}
  for _,nm in ipairs({"RequestPopupMenu","RequestAddMenu","OpenMenuInfo"}) do
   local orig=FM[nm]
   if type(orig)=="function" and not rawget(FM,"__lab_"..nm) then
    FM[nm]=function(a,b,...)
     local target=type(a)=="string" and a or (type(b)=="string" and b or nil)
     if target and blocked[tostring(target):lower()] then return true end
     return orig(a,b,...)
    end
    rawset(FM,"__lab_"..nm,true)
   end
  end
 end
end
-- Keep the user's verified manual-fire choice through local profile resets.
-- Stock MobileModelLoadingWidget otherwise exits before subscribing to
-- DataSources.inGame.HUD.isCDNRunning. Enable the real status indicator.
if Dvar then
 local get,set
 for k,v in pairs(Dvar) do
  local key=tostring(k)
  if key:find("9e5be3b4bba4e0e",1,true) then get=v
  elseif key:find("2414681ecab880f",1,true) then set=v end
 end
 if get and set and not get("#x364633f522c2373e2") then set("#x364633f522c2373e2",1) end
end
local function native(h)
 for k,v in pairs(Engine or {}) do if tostring(k):find(h,1,true) then return v end end
end
local get=native("7b17d94988fd5d0")
if not get then return "Waiting for control profile API" end
if not get("AutoFireAllowsManualFire") then
 native("9694388d6dac134")("AutoFireAllowsManualFire",1)
 native("b81a5136c5503e4")("updategamerprofile 0",0)
end
return "Manual fire enabled="..tostring(get("AutoFireAllowsManualFire"))

end)

-- Self-driving heartbeat, armed at the top of the chunk so the early returns
-- below cannot skip it. Pushing a chunk into the UI state every 1.5 s is what
-- corrupted the engine (crash at libgame+0x4a880b8), so after the first push
-- the menu drives itself from the UI root timer.
do
 if not rawget(_G,"__labBeatOn") then
  local beat
  local function onBeat() local b=rawget(_G,"__labBeat") if type(b)=="function" then b() end end
  local function setDone(w,fn) w.onComplete=fn return true end
  local function arm()
   local r=rawget(_G,"LUI")
   r=r and r.primaryRoot
   if r==nil then return false end
   local ok,w=pcall(r.Wait,r,600)
   if not ok or w==nil then return false end
   return pcall(setDone,w,onBeat)
  end
  beat=function()
   rawset(_G,"__labBeatCount",(rawget(_G,"__labBeatCount") or 0)+1)
   local f=rawget(_G,"__labTick")
   if type(f)=="function" then pcall(f) end
   if not arm() then
    pcall(function()
     local fm=LUI.FlowManager
     local flow=fm.GetFlowManager(LUI.primaryRoot)
     local top=fm.GetStackTop(flow)
     local m=top and top.menu
     if m then
      local ok,w=pcall(m.Wait,m,600)
      if ok and w then pcall(setDone,w,onBeat) end
     end
    end)
   end
  end
  rawset(_G,"__labBeat",beat)
  if arm() then rawset(_G,"__labBeatOn",true) end
 end
end
-- 原生函数按哈希前缀取，统一走 core 的缓存（命中后一次 rawget 复核，不再 pairs 全表）。
-- 取不到仍然抛：调用方拿不到函数时的行为不变。
local function native(t,h) local v=Lab.fn(t,h) if v==nil then error("Missing native "..h) end return v end
local lab=rawget(_G,"ProjectWZMLocalCustomization")
if not lab or not lab.autoReady then
 local flow=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
 local initialTop=LUI.FlowManager.GetStackTop(flow)
 if not initialTop or initialTop.name~="MainMenuMobile" then return "waiting-mobile-boot" end
 if not rawget(_G,"ProjectWZMSetLocalMode") then
Lab.once('local-dvar-setup', function()
-- Run only the original local-play dvar setup, without navigating menus.
MenuBuilder.LoadFile("mainmenuoffline")
local module=package.loaded["ui.generated.menus.mainmenuoffline"]
if type(module)~="table" then error("Original offline menu module unavailable") end
local _,post=debug.getupvalue(module.MainMenuOffline,1)
local _,localPlay=debug.getupvalue(post,2)
local _,enterLocal=debug.getupvalue(localPlay,3)
local _,reset=debug.getupvalue(enterLocal,1)
if debug.getinfo(reset,"S").linedefined~=86 then error("Wrong original reset function") end
reset()
rawset(_G,"ProjectWZMSetLocalMode",reset)
return "Original offline dvar setup applied without navigation"

end)

 end
 -- A delayed stock party/config callback can change the stats source after
 -- initial mode setup. Reassert it only during local lobby initialization.
 if native(Engine,"dabaa414ed6aabd")(0)~=CoD.StatsSource.OFFLINE then
  ProjectWZMSetLocalMode()
 end
 if not native(Engine,"9258f49f515f97b")() then
Lab.once('local-mp-fence', function()
local module=package.loaded["ui.utils.mp.FenceMP"]
if not module then error("Original MP fence module unavailable") end
local fence=rawget(_G,"ProjectWZMMPFence")
if not fence then
 fence=module.FenceMP.new()
 rawset(_G,"ProjectWZMMPFence",fence)
 fence:Start(fence._gameModeKey)
end
fence:UpdateState()
return "Original MP fence: state="..tostring(fence._state).." mode="..tostring(fence._gameModeKey).." verify="..tostring(fence._shouldVerifyGameMode)

end)

  return "waiting-mp-assets"
 end
 native(Fences,"5d874d3bfe6fcb3")(0,"PLAYERSTATS_OFFLINE")
Lab.once('local-stats-reset', function()
-- Initialize only the isolated lab's offline stats using its own reset path.
 -- 引擎在引导/切菜单时会把统计源切回 ONLINE：重新钉一遍本地模式，下一拍再来（不抛错）。
local srcNow=native(Engine,"dabaa414ed6aabd")(0)
if srcNow~=CoD.StatsSource.OFFLINE then
 local rel=rawget(_G,'ProjectWZMSetLocalMode')
 if type(rel)=='function' then rel() end
 return "waiting-local-reset"
end
 -- 围栏已经 PASSING 就是目标已达成（本地模式初始化会顺手做掉）：此时 205ded… 回答「不需要复位」，
 -- 不能因此永远 pending，否则引导完成后仍每拍重试；统计源一回退就抛错，把整条泵打死。
if not native(Fences,"205dedc43301538")(0,CoD.StatsSource.OFFLINE) then
 if native(Fences,"6c6d08978b8c65")(0,"PLAYERSTATS_OFFLINE")==LUI.Fence.FenceObjectState.PASSING then
  return "fence-already-passing"
 end
 return "waiting-local-reset"
end
native(Fences,"882c95f1b7be433")(0,CoD.StatsSource.OFFLINE)
local state=native(Fences,"5d874d3bfe6fcb3")(0,"PLAYERSTATS_OFFLINE")
return "Original offline stats reset invoked; fence state="..tostring(state)

end)

 if native(Fences,"6c6d08978b8c65")(0,"PLAYERSTATS_OFFLINE")~=LUI.Fence.FenceObjectState.PASSING then return "waiting-local-stats" end
Lab.once('local-catalog', function()
-- Diagnostic catalog access for the separate lab's OFFLINE profile only.
-- Catalog presence is not proof that every model/dependency is installed.
local stats=native(Engine,"dabaa414ed6aabd")
if stats(0)~=CoD.StatsSource.OFFLINE then error("Offline profile required") end
local previous=rawget(_G,"ProjectWZMLocalCustomization")
if previous and previous.activeOperatorUnlocked==OPERATOR.IsUnlocked then return "Local customization already configured" end
local lab={operators={},skins={},originals={}}
rawset(_G,"ProjectWZMLocalCustomization",lab)
local rows=native(StringTable,"fd4e49a34dd43ae")
for _,entry in ipairs({{CSV.operators,lab.operators},{CSV.operatorSkins,lab.skins}}) do
 for i=0,rows(entry[1].file)-1 do
  local row=CSV.ReadRow(entry[1],i)
  if row and row.ref and row.ref~="" then entry[2][row.ref]=row end
 end
end
local function offline(controller) return controller==0 and stats(controller)==CoD.StatsSource.OFFLINE end
-- New-item badges require the unavailable online inventory. The original UI
-- already has a supported disabled path for these optional indicators.
lab.originals.breadcrumbsEnabled=CONDITIONS.IsMobileBreadcrumbsEnabled
CONDITIONS.IsMobileBreadcrumbsEnabled=function() return false end
lab.originals.operatorUnlocked=OPERATOR.IsUnlocked
OPERATOR.IsUnlocked=function(controller,ref,...)
 if offline(controller) and lab.operators[ref] then return true end
 return lab.originals.operatorUnlocked(controller,ref,...)
end
lab.activeOperatorUnlocked=OPERATOR.IsUnlocked
-- Keep the original accessor for the explicit offline-source adapter. Do not
-- change game mode as a side effect of reading an equipment field.
lab.originals.playerDataIO=PLAYER_DATA.IO
lab.originals.lootUnlocked=LOOT.IsUnlocked
LOOT.IsUnlocked=function(controller,kind,ref,...)
 if offline(controller) and ((kind==LOOT.itemTypes.OPERATOR and lab.operators[ref]) or (kind==LOOT.itemTypes.OPERATOR_SKIN and lab.skins[ref])) then return true end
 return lab.originals.lootUnlocked(controller,kind,ref,...)
end
-- The stock selection handlers issue uploadstats even from local menus.
-- Keep local selections local; no upload command is sent by this diagnostic.
for key,fn in pairs(Engine) do
 if tostring(key):find("b81a5136c5503e4",1,true) or tostring(key):find("7c75e608ea39b5c",1,true) then
  lab.originals[tostring(key)]=fn
  Engine[key]=function(command,...)
   if type(command)=="string" and command:lower():match("^%s*uploadstats%s*$") then return end
   return fn(command,...)
  end
 end
end
local n,s=0,0
for _ in pairs(lab.operators) do n=n+1 end
for _ in pairs(lab.skins) do s=s+1 end
return "Local catalog checks configured: "..n.." operators, "..s.." skin rows; model completeness unverified"

end)
Lab.once('local-profile-io', function()
local lab=rawget(_G,"ProjectWZMLocalCustomization")
if not lab then error("Local customization setup required") end
local original=lab.originals.playerDataIO
local getIO
getIO=Lab.fn(PlayerData,"8b73907b55c4d71")
if not getIO then error("Native profile IO missing") end
PLAYER_DATA.IO=function(controller,group,mode,source,skipRemap)
 if controller~=0 then return original(controller,group,mode,source,skipRemap) end
 if group==CoD.StatsGroup.Ranked and not CONDITIONS.IsDMZMatch() and not skipRemap then group=PLAYER_DATA.GetBRLeaguePlayStatsGroupIfActive(group) end
 -- Native argument 4 is StatsSource; nil argument 3 preserves the real mode.
 return getIO(controller,group,mode,CoD.StatsSource.OFFLINE)
end
lab.explicitLocalIO=true
OPERATOR.IsUnlocked=function(controller,ref,...)
 if controller==0 and lab.operators[ref] then return true end
 return lab.originals.operatorUnlocked(controller,ref,...)
end
lab.activeOperatorUnlocked=OPERATOR.IsUnlocked
LOOT.IsUnlocked=function(controller,kind,ref,...)
 if controller==0 and ((kind==LOOT.itemTypes.OPERATOR and lab.operators[ref]) or (kind==LOOT.itemTypes.OPERATOR_SKIN and lab.skins[ref])) then return true end
 if lab.weaponItemAvailableForRef and lab.weaponItemAvailableForRef(controller,kind,ref) then return true end
 return lab.originals.lootUnlocked(controller,kind,ref,...)
end
return "Native profile IO explicitly uses the local stats source without changing game mode"

end)
do
 local lab=ProjectWZMLocalCustomization
 if not lab.weaponItemAvailableForRef then
  local function isLocalProfile(controller)
   -- The mobile menu can report its online default even when the Lab's
   -- loadout adapter reads and writes the offline profile explicitly.
   return controller==0 and lab.explicitLocalIO==true
  end
  local weaponItemKinds={
   attachment=LOOT.itemTypes.ATTACHMENT,
   camo=LOOT.itemTypes.CAMO,
   gun_screen=LOOT.itemTypes.GUN_SCREEN,
   reticle=LOOT.itemTypes.RETICLE,
   sticker=LOOT.itemTypes.STICKER,
   weapon_charm=LOOT.itemTypes.CHARM,
  }
  local function weaponItemKind(id)
   if type(id)~="number" or id<=0 then return nil end
   local kind=weaponItemKinds[LOOT.GetItemCategoryFromID(id)]
   if kind and LOOT.IsItemAvailableForCurrentProjectFromLootId(id) then return kind end
  end
  local function weaponItemAvailableForRef(controller,kind,ref)
   if not isLocalProfile(controller) or type(ref)~="string" or kind==nil then return false end
   local id=LOOT.GetItemIDFromRef(ref)
   return weaponItemKind(id)==kind
  end
  local originalUnlockedWithID=LOOT.IsUnlockedWithID
  LOOT.IsUnlockedWithID=function(controller,id,...)
   if isLocalProfile(controller) and weaponItemKind(id) then return true end
   return originalUnlockedWithID(controller,id,...)
  end
  local originalWeaponLevel=PROGRESSION.GetWeaponLevel
  local originalWeaponDisplayLevel=PROGRESSION.GetWeaponDisplayLevel
  local originalWeaponCurrentLevelXP=PROGRESSION.GetWeaponCurrentLevelXP
  local function maxLevelRef(controller,ref)
   if not isLocalProfile(controller) or type(ref)~="string" then return nil end
   local baseRef=ref:gsub("_mp$","")
   if PROGRESSION.GetMaxWeaponLevel(baseRef)>0 then return baseRef end
  end
  PROGRESSION.GetWeaponLevel=function(controller,ref,...)
   local baseRef=maxLevelRef(controller,ref)
   if baseRef then return PROGRESSION.GetMaxWeaponLevel(baseRef) end
   return originalWeaponLevel(controller,ref,...)
  end
  PROGRESSION.GetWeaponDisplayLevel=function(controller,ref,...)
   local baseRef=maxLevelRef(controller,ref)
   if baseRef then return PROGRESSION.GetMaxWeaponDisplayLevel(baseRef) end
   return originalWeaponDisplayLevel(controller,ref,...)
  end
  PROGRESSION.GetWeaponCurrentLevelXP=function(controller,ref,...)
   local baseRef=maxLevelRef(controller,ref)
   if baseRef then return PROGRESSION.GetWeaponMaxLevelXP(controller,baseRef) end
   return originalWeaponCurrentLevelXP(controller,ref,...)
  end
  lab.weaponItemAvailableForRef=weaponItemAvailableForRef
 end
end
Lab.once('local-gunsmith', function()
-- 枪匠 / 迷彩全解（对齐参考包 WZM310_Omnimovement 的 gunsmithEnforcer）：
-- 上面 weaponItemAvailableForRef 只放开了「迷彩 / 配件条目」，迷彩格子本身、
-- 精通迷彩（金 / 铂金 / 原子）和 MW2023 系列的武器大师迷彩还卡在
-- PROGRESSION 的解锁判定、武器等级和挑战完成上。
-- 只替换本地档案（controller 0）的判定函数：不写档案、不改进度，重启即恢复。
local lab=rawget(_G,"ProjectWZMLocalCustomization")
if not lab then return "waiting-local-profile" end
if lab.gunsmithFull then return "gunsmith-already" end
-- 引导体会在 UI 库就绪之前反复执行：API 表还没出现时绝不能置位，
-- 否则这个 VM 里的解锁永远不会装上（第一次跑就 latch 是 d107 没生效的原因）。
local cond,prog,loot,att,weapon,gs,chal,loadout=
 rawget(_G,"CONDITIONS"),rawget(_G,"PROGRESSION"),rawget(_G,"LOOT"),rawget(_G,"ATTACHMENT"),
 rawget(_G,"WEAPON"),rawget(_G,"GUNSMITH"),rawget(_G,"Challenge"),rawget(_G,"LOADOUT")
if type(prog)~="table" or type(weapon)~="table" then return "waiting-camo-api" end
local function localCtl(c) return c==nil or c==0 end
-- 只在同一个 VM 里包一次（lab.gunsmithFull 兜住），原始函数直接用闭包捕获，
-- 不能再按名字存进一张表 —— LOOT/PROGRESSION/ATTACHMENT 都有同名的 IsUnlocked。
local function wrap(t,key,make)
 if type(t)~="table" or type(t[key])~="function" then return end
 t[key]=make(t[key])
end
-- 只放行「真实存在」的 ref/id（对齐参考包 gunsmithEnforcer 的 validRef/validId）。
-- 以前只按 controller 判断就返回 true，空 ref / "none" / "weapon_none" / LOOT.emptyID
-- 也会被当成已解锁 —— 这就是「几百个重复迷彩、乱码迷彩也能解锁」的来源。
local emptyId=(type(loot)=="table" and loot.emptyID) or nil
local function validRef(ref)
 return type(ref)=="string" and ref~="" and ref~="none" and ref~="weapon_none"
end
local function validId(id)
 return id~=nil and id~=0 and (emptyId==nil or id~=emptyId)
end
local function unlockRef(t,key,pos)
 wrap(t,key,function(orig)
  return function(c,a,b,...)
   local ref=(pos==1) and a or b
   if localCtl(c) and validRef(ref) then return true end
   return orig(c,a,b,...)
  end
 end)
end
local function unlockId(t,key)
 wrap(t,key,function(orig)
  return function(c,id,...) if localCtl(c) and validId(id) then return true end return orig(c,id,...) end
 end)
end
unlockId(loot,"IsUnlockedWithID") unlockId(loot,"IsItemEquippable") unlockId(prog,"IsUnlockedWithID")
-- (controller, itemType, ref) / (controller, weaponRef, attachRef) / (controller, camoRef)
unlockRef(loot,"IsUnlocked",2) unlockRef(prog,"IsUnlocked",2)
unlockRef(att,"IsUnlocked",2) unlockRef(weapon,"IsCamoUnlocked",1)
if type(loot)=="table" then loot.IsItemOnProgressionBlacklist=function() return false end end
if type(cond)=="table" then
 cond.IsMobilePrestigeCamosEnabled=function() return true end
 cond.IsGunsmithCustomizationRemoveAllEnabled=function() return true end
 -- 参考包里还有这三条：MW2023 的枪匠/迷彩数据由新的 setup 校验把关，
 -- 校验开着会把这些条目当作「非法配置」过滤掉，界面就读成空列表。
 cond.IsMagellanJupiterEnabled=function() return true end
 cond.IsPlayerDataWeaponSetupsValidationEnabled=function() return false end
 cond.IsPlayerLoadoutBlacklistValidationEnabled=function() return false end
end
if type(loadout)=="table" then
 if type(loadout.ValidatePlayerDataWeaponSetups)=="function" then loadout.ValidatePlayerDataWeaponSetups=function() end end
 if type(loadout.ValidatePlayerDataWeaponSetupsForStatsGroup)=="function" then loadout.ValidatePlayerDataWeaponSetupsForStatsGroup=function() end end
  -- 手机版会用 MobileValidatePerkPackage 把装备了自定义技能包(索引5..9)的配装改回默认包；
  -- 老外 build 202612150935 gfx.lua:6286-6292 把它换成空函数，保住玩家选的技能包。
  if type(loadout.MobileValidatePerkPackage)=="function" then loadout.MobileValidatePerkPackage=function() end end
end
if type(prog)=="table" then
 prog.AreGoldPlatAndPolyatomicCamosUnlocked=function() return true end
 prog.IsWeaponMaxLevel=function() return true end
end
if type(weapon)=="table" then weapon.IsGoldCamoUnlocked=function() return true end end
if type(chal)=="table" then chal.IsChallengeComplete=function() return true end end
-- MW2023 武器大师迷彩：参考包那套判定之外，这几个接口也得放开（只读判定）。
if type(prog)=="table" then
 prog.ShouldUnlockAll=function() return true end
 prog.ShouldUnlockReleased=function() return true end
end
if type(weapon)=="table" then
 local origCount=weapon.GetMasterChallengeCompletionCount
 if type(origCount)=="function" then
  weapon.GetMasterChallengeCompletionCount=function(c,ref,...)
   if localCtl(c) then return 99 end
   return origCount(c,ref,...)
  end
 end
 local function patchCamo(orig)
  return function(c,ref,...)
   local res=orig(c,ref,...)
   if localCtl(c) and type(res)=="table" then
    for _,k in ipairs({"isUnlocked","unlocked","isAvailable","available","isOwned","owned"}) do
     if res[k]~=nil then res[k]=true end
    end
   end
   return res
  end
 end
 wrap(weapon,"GetCamoDataForWeaponAndRef",patchCamo)
 wrap(weapon,"GetCamoDataForRef",patchCamo)
end
if type(gs)=="table" then
 gs.AreAnyModSlotsUnlocked=function() return true end
 gs.CountModSlotsUnlocked=function() return 5 end
 wrap(gs,"GetCategoryLockDetails",function(orig)
  return function(c,ref,...)
   local res=orig(c,ref,...)
   if localCtl(c) and type(res)=="table" then
    for _,e in pairs(res) do if type(e)=="table" then e.isLocked=false e.unlockLevel=0 end end
   end
   return res
  end
 end)
end
-- 武器等级：UI 走 GetWeaponProgress（返回 rank/xp），老版只盖了 GetWeaponLevel 那三个。
if type(prog)=="table" and type(prog.GetWeaponProgress)=="function" then
 local progress=prog.GetWeaponProgress
 local cache={}
 prog.GetWeaponProgress=function(c,ref,...)
  if localCtl(c) and type(ref)=="string" then
   local hit=cache[ref]
   if hit then return hit end
   local ml=prog.GetMaxWeaponLevel(ref)
   if type(ml)=="number" and ml>0 then
    local ok,xp=pcall(prog.GetWeaponLevelMinXP,c or 0,ref,ml)
    if not ok or type(xp)~="number" then xp=999999 end
    hit={rank=ml,xp=xp} cache[ref]=hit
    return hit
   end
  end
  return progress(c,ref,...)
 end
end
lab.gunsmithFull=true
return "gunsmith-unlocked"
end)
Lab.once('equip-store', function()
 -- 配装持久化：直接沿用 otherwzm defaultLua:320-408 的 records 模型。
 -- 每次新 UI VM 都按 records 顺序完整恢复并读回严格验值；不设 alreadyApplied、
 -- 不维护树形快照，也不做 30ms 预算补写/reapply/flush。
 local lab=ProjectWZMLocalCustomization
 if lab.persistence then return end
 local store={nodes=setmetatable({},{__mode="k"}),pending={},restoring=false,metas={},restored=0,failed=0}
 lab.persistence=store
 local allowed={}
 for _,name in ipairs({"PrivateLoadouts","WZPrivateLoadouts","RankedLoadouts","WZRankedLoadouts","NonGame"}) do
  if CoD.StatsGroup[name]~=nil then allowed[CoD.StatsGroup[name]]=true end
 end
 local function quote(s)
  return '"'..s:gsub('[%z\1-\31\\"]',function(c) return string.format('\\u%04x',string.byte(c)) end)..'"'
 end
 local function scalar(v)
  if type(v)=="string" then return quote(v) end
  if type(v)=="boolean" or type(v)=="number" then return tostring(v) end
  return nil
 end
 local function record(meta,value)
  if store.restoring or not allowed[meta.group] or not scalar(value) then return end
  local path={}
  for i,k in ipairs(meta.path) do if not scalar(k) then return end;path[i]=scalar(k) end
  if #path==0 then return end
  if meta.group==CoD.StatsGroup.NonGame then
   local key=tostring(meta.path[1]):lower()
   if not (key:find("operator") or key:find("loadout") or key:find("customization") or key:find("weapon")) then return end
  end
  store.pending[#store.pending+1]='{"group":'..meta.group..',"mode":'..(scalar(meta.mode) or 'null')
    ..',"path":['..table.concat(path,',')..'],"value":'..scalar(value)..'}'
 end
 local track
 track=function(node,meta)
  if type(node)~="userdata" then return end
  store.nodes[node]=meta
  local mt=debug.getmetatable(node)
  if type(mt)~="table" then error("Equipment userdata has no metatable") end
  if store.metas[mt] then return end
  local original=mt.__index
  if type(original)~="function" and type(original)~="table" then return end
  store.metas[mt]=original
  mt.__index=function(self,key)
   local value
   if type(original)=="function" then value=original(self,key) else value=original[key] end
   local info=store.nodes[self]
   if info then
    if key=="set" and type(value)=="function" then
     return function(target,newValue,...)
      local result=value(target,newValue,...)
      if result~=false then record(info,newValue) end
      return result
     end
    elseif type(value)=="userdata" and (type(key)=="string" or type(key)=="number") then
     local path={};for i,k in ipairs(info.path) do path[i]=k end;path[#path+1]=key
     track(value,{group=info.group,mode=info.mode,path=path})
    end
   end
   return value
  end
 end
 local originalIO=PLAYER_DATA.IO
 PLAYER_DATA.IO=function(controller,group,mode,...)
  local node=originalIO(controller,group,mode,...)
  if controller==0 and allowed[group] and node then track(node,{group=group,mode=mode,path={}}) end
  return node
 end
 store.restoring=true
 for _,op in ipairs(rawget(_G,"ProjectWZMSavedEquipment") or {}) do
  if allowed[op.group] then
   local ok=pcall(function()
    local node=PLAYER_DATA.IO(0,op.group,op.mode)
    for _,key in ipairs(op.path) do node=node[key] end
    node:set(op.value)
    if node:get()~=op.value then error("Equipment restore verification failed") end
   end)
   if ok then store.restored=store.restored+1 else store.failed=store.failed+1 end
  end
 end
 store.restoring=false
 -- Prime the userdata metatable even when the saved profile is empty.
 PLAYER_DATA.IO(0,LOADOUT.GetLoadoutStatsGroup())
 store.drain=function()
  if #store.pending==0 then return nil end
  local result='equipment-save:['..table.concat(store.pending,',')..']'
  store.pending={}
  return result
 end
 store.stats=function()
  return {restored=store.restored,failed=store.failed,mismatch=0}
 end
end)
Lab.once('equip-preview-guard', function()
local lab=rawget(_G,"ProjectWZMLocalCustomization")
if not lab then error("Local profile configuration required") end
local original=CLIENTCHARACTER.InvalidatePlayerCustomizationVersion
if lab.previewWrapper==original then return "Preview refresh already guarded" end
lab.previewWrapper=function(controller,...)
 if controller~=0 then return original(controller,...) end
 -- There is no online party in the isolated profile. The original routine
 -- concatenates each party's localPlayerModelIndex unconditionally, even when
 -- the 3D scene is ready but that party data source has no local member.
 for _,path in ipairs({Lobby.AllMembersPath,Lobby.SquadMembersPath}) do
  local index=CLIENTCHARACTER.GetLocalPlayerCharacterIndex(controller,path)
  if type(index)=="number" then
   LUI.DataSourceInGlobalModel.new(path.."."..index..".clientCharacterCustomizationVersion"):SetValue(controller,-1)
  end
 end
 -- Refresh the actual solo character when the owning menu regains focus.
 lab.pendingPreviewRefresh=true
end
CLIENTCHARACTER.InvalidatePlayerCustomizationVersion=lab.previewWrapper
return "Solo refresh tolerates absent online party indices; lobby refresh queued"

end)
Lab.once('equip-local-menu', function()
-- Original generated UI with a local post-load handler, reapplied on lazy reload.
local lab=rawget(_G,"ProjectWZMLocalMenu")
if not lab or lab.build~=MenuBuilder.BuildRegisteredType then
 lab={originalLoadFile=MenuBuilder.LoadFile,patched={},build=MenuBuilder.BuildRegisteredType}
 rawset(_G,"ProjectWZMLocalMenu",lab)
 local _,constructors=debug.getupvalue(MenuBuilder.BuildRegisteredType,1)
 lab.prepare=function()
  local constructor=constructors.mainmenumobile
  if type(constructor)~="function" then error("Mobile constructor missing") end
  if not lab.patched[constructor] then
   if debug.getinfo(constructor,"S").linedefined~=685 then error("Unexpected build constructor") end
   local _,post=debug.getupvalue(constructor,2)
   if type(post)~="function" or debug.getinfo(post,"S").linedefined~=345 then error("Unexpected post-load") end
   lab.patched[constructor]=post
   debug.setupvalue(constructor,2,function(menu,controller,options)
    menu._controllerIndex=controller
    lab.menu=menu
   end)
  end
  -- FlowManager treats nil as an unfenced local menu. An empty group still
  -- creates an uninitialized FenceGroup and can fail when restoring the menu.
  FenceGroups.MainMenuMobile=nil
 end
 -- 只做 Beta8 原样的事：LoadFile 之后补一次 prepare()。
 -- 不在这里拦 mobilegmsmenu / RequestAddMenu：那张卡是引擎自己导航的，拦下来会把
 -- 引擎的菜单加载吞成 nil（引擎判成加载失败 → 整个前端重建，表现就是「点地图卡重载大厅」）。
 -- 打开 labmodeselect 只走卡上的 button_action 处理器。
 MenuBuilder.LoadFile=function(name,...)
  local result=lab.originalLoadFile(name,...)
  if type(name)=="string" and name:lower()=="mainmenumobile" then lab.prepare() end
  return result
 end
end
MenuBuilder.LoadFile("mainmenumobile")
lab.prepare()
if not DataSources.frontEnd.lobby.isMatchMaking then InitLobbyDataSources() end
for _,name in ipairs({"IsFTUEMobileEnabled","IsFTUEMobileFrontEndEnabled"}) do
 CONDITIONS[name]=function() return false end
end
local manager=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
for _,menu in ipairs(manager.menuInfoStack) do
 if menu.name=="MainMenuMobile" and menu.fenceGroup then
  local group=menu.fenceGroup
  rawset(group,"Frame",function(self) self._state=LUI.FenceGroup.STATE.pass end)
  rawset(group,"Passes",function(self) return true end)
 end
end
return "Original mobile UI prepared; local handler will be reapplied on lazy reload"

end)
Lab.once('equip-gearup', function()
local lab=rawget(_G,"ProjectWZMLocalCustomization")
if not lab then error("Local customization required") end
if lab.gearUpPrepared then return "Local Gear Up already prepared" end
local _,constructors=debug.getupvalue(MenuBuilder.BuildRegisteredType,1)
local patched={}
local function prepare()
 local constructor=constructors.mobilecustomizationhub
 if type(constructor)~="function" or patched[constructor] then return end
 local _,post=debug.getupvalue(constructor,1)
 if type(post)~="function" or debug.getinfo(post,"S").linedefined~=349 then error("Unexpected Gear Up post-load") end
 local _,playerCard=debug.getupvalue(post,4)
 if type(playerCard)~="function" or debug.getinfo(playerCard,"S").linedefined~=175 then error("Unexpected player-card initializer") end
 patched[constructor]=playerCard
 -- The isolated profile has no online Social entry. Use a neutral local card
 -- instead of allowing the stock invalid-entry check to navigate back.
 debug.setupvalue(post,4,function(menu,controller)
  if controller~=0 then return playerCard(menu,controller) end
  menu._playerData={isValidEntry=true,emblemIndex=0,background=0,cardIndex=0}
 end)
end
local original=MenuBuilder.LoadFile
MenuBuilder.LoadFile=function(name,...)
 local result=original(name,...)
 if type(name)=="string" and name:lower()=="mobilecustomizationhub" then prepare() end
 return result
end
MenuBuilder.LoadFile("mobilecustomizationhub")
prepare()
lab.gearUpPrepared=true
return "Gear Up uses a neutral local player card; native loadouts and operator handlers preserved"

end)

 FrontEndScene.SetGameModeLobbyScene()
 native(Fences,"5d874d3bfe6fcb3")(0,"CLIENT_CONNECT")
 ProjectWZMLocalCustomization.autoReady=true
end

local lab=rawget(_G,"ProjectWZMLocalCustomization")
-- Restore the asset initialization from the original MainMenuMobile post-load.
-- Run once per Lua session; do not restart prefetch on every bridge tick.
-- Leave the engine's transient loading pauses and storage limits intact.
if lab and lab.autoReady and not lab.streamingInitialized then
 native(Streaming,"6e493c1b436663f6")(true)
 native(DownloadManager,"a8afce13fe619f24")()
 -- 启动页资源页的「高清资源串流」：关掉时不启动 mainHub 预取。
 -- boot_page（本段之后才执行）把存档灌进 lab.rendererOptions；这里先读 pre 里的存档值。
 local ss=rawget(_G,'ProjectWZMSavedSettings')
 local g=type(ss)=='table' and ss.gfx
 local md=type(g)=='table' and tonumber(g.map_detail_dl) or nil
 if md==nil and type(lab.rendererOptions)=='table' then md=tonumber(lab.rendererOptions.map_detail_dl) end
 if md==0 then native(Prefetch,"49c3daa7c502684d")("mainHub")
 else native(Prefetch,"9b55c27cd76b4eea")("mainHub") end
 native(CDNI,"6dd5cbe52b548a7e")()
 lab.streamingInitialized=true
end
-- Local map selection. Optional maps download only after explicit selection.
Lab.once('page-map-packs', function()
-- Only maps whose zone files were found ready in the active 3.10 manifest.
-- Old desktop map-list entries are not valid mobile content references.
-- 菜单泵把运行时自证可用的蓝图名册交给 JS（仅内存队列，经 botbp: 返回值；不写盘）。
rawset(_G,'ProjectWZMLabPushBotBP',function(s) Lab.queue.push('botbp',s) end)
rawset(_G,'ProjectWZMMPMaps',{
 {ref='mp_mgl_hardhat',name='工地'},
 {ref='mp_mgl_rust',name='油厂'},
 {ref='mp_mgl_slaughterhouse',name='肉厂'},
 {ref='mp_mgl_crash2',name='坠机之地'}
})
-- 旧版经典地图（2.11.3 转制）：和老外同一份契约 —— harness 在引导体之前
-- rawset(_G,'ProjectWZMOldMapsFound',{...})，只放 zone 文件真的落盘过的 ref。
-- 老外 defaultLua:546-554 做的就是这段映射；名字改中文，和上面四张基础图一致。
-- 没接 harness 时 found 是 nil：两张图都不进多人列表，页面显示「未安装」。
-- 经典地图：已装的并进多人地图表（按 ref 去重；harness 的探测是 1.5 s 后才写，
-- 所以这个函数由大厅每拍再调一次，不能只在引导时读一次）。
-- 「已安装」是单调集合：装上就不再回退。旧版每次都用 JS 这一拍推来的 found 重建 packs，
-- 打完一局回大厅的那几拍 found 可能是 nil 或空表（安装器重扫），于是两张图当场变回「未安装」，
-- 再点一次安装又全变已安装 —— 就是玩家看到的那条。这里改成并集累积，永不缩。
local mapPacksKnown={}
-- 已装集合的大小，合并时当签名用（boot_page 的 mergeMapPacks）：只增不减，所以计数就够了。
local mapPacksKnownN=0
-- 泵每拍调一次（大厅要把清单并进多人地图表），常量表不能跟着重建。
local MAP_PACK_NAMES={mp_mgl_catedral='教堂',mp_mgl_luxury='酒店',mp_scrapyard_mobile='废料场',
                      mp_mgl_shipment_iw9='货船',mp_shoothouse2_mobile='攻坚训练场',
                      mp_mgl_favela_alt='像素贫民窟',mp_mgl_nuketown='核弹小镇'}
-- Converted maps that run on another engine map. Nuketown has no Grind banks; foreign runs it as Hardhat area 201.
local MAP_PACK_DEFS={
 mp_mgl_nuketown={name='核弹小镇',map='mp_mgl_hardhat',locale=201,nomodes={grind=true}},
}
-- 「还没有见过任何一份 found」的哨兵。found 为 nil 时 nil==nil 会被当成「没变」，
-- 第一次合并就被跳过了，所以初值不能是 nil。
local NO_FOUND={}
local mergedFound=NO_FOUND
local mergedN=-1
local mergedEpoch=-1
local mapReadyKnown={}
local function mergeMapPacks()
 local found=rawget(_G,'ProjectWZMOldMapsFound')
 local ready=rawget(_G,'ProjectWZMOldMapsReady')
 if type(ready)~='table' then ready=found end
 local epoch=tonumber(rawget(_G,'ProjectWZMOldMapEpoch')) or 0
 -- 安装/删除会递增 epoch：只有这条权威通知才允许重建并缩小集合；普通空快照仍单调不缩，避免重扫闪烁。
 if mergedFound==found and mergedN==mapPacksKnownN and mergedEpoch==epoch then return end
 mergedFound=found
 mergedEpoch=epoch
 local names=MAP_PACK_NAMES
 local mp=rawget(_G,'ProjectWZMMPMaps')
 if epoch>0 then
  mapPacksKnown={} mapPacksKnownN=0 mapReadyKnown={}
  if type(mp)=='table' then
   for i=#mp,1,-1 do if names[tostring(mp[i] and mp[i].ref)] then table.remove(mp,i) end end
  end
 end
 if type(found)=='table' then
  for i=1,#found do
   local r=found[i]
   if type(r)=='string' and not mapPacksKnown[r] then
    mapPacksKnown[r]=true mapPacksKnownN=mapPacksKnownN+1
   end
  end
 end
 local known={}
 for k in pairs(mapPacksKnown) do known[#known+1]=k end
 if type(ready)=='table' then
  for i=1,#ready do local r=ready[i]; if type(r)=='string' and names[r] then mapReadyKnown[r]=true end end
 end
 local packs={}
 for k in pairs(mapReadyKnown) do if names[k] then packs[k]=true end end
 if type(mp)=='table' then
  local have={}
  for i=1,#mp do have[tostring(mp[i] and mp[i].ref)]=true end
  for i=1,#known do
   local ref=known[i]
   if type(ref)=='string' and names[ref] then
    if not have[ref] then
     local def=MAP_PACK_DEFS[ref]
     local e={ref=ref,name=names[ref]}
     if def then e.map=def.map e.locale=def.locale e.nomodes=def.nomodes end
     mp[#mp+1]=e have[ref]=true
    end
   end
  end
 end
 rawset(_G,'ProjectWZMMapPacks',packs)
 local lb=rawget(_G,'ProjectWZMLocalCustomization')
 if type(lb)=='table' then lb.mapPacks=packs end
 mergedN=mapPacksKnownN
end
mergeMapPacks()
rawset(_G,'__labMergeMapPacks',mergeMapPacks)
rawset(_G,'ProjectWZMModeOK',function(mapRef,modeRef)
 local mp=rawget(_G,'ProjectWZMMPMaps')
 if type(mp)=='table' then for i=1,#mp do local m=mp[i]; if m.ref==mapRef and m.nomodes and m.nomodes[modeRef] then return false end end end
 return true
end)
rawset(_G,'ProjectWZMRealMap',function(ref)
 local mp=rawget(_G,'ProjectWZMMPMaps')
 if type(mp)=='table' then for i=1,#mp do local m=mp[i]; if m.ref==ref and m.map then return m.map,m.locale end end end
 return ref,nil
end)
rawset(_G,'ProjectWZMMPModes',{
 {ref='war',name='团队死斗'},
 {ref='dom',name='占领'},
 {ref='koth',name='热点'},
 {ref='conf',name='击杀确认'},
 {ref='sd',name='爆破'},
 {ref='dm',name='个人竞技',ffa=true},
 -- 另外 7 个照老外的多人模式表补上（他们的 MODEDESC 同一批 ref）。
 -- ref 是引擎的模式 id，和老外同源；能不能开起来要逐张图实测。
 {ref='gun',name='军备竞赛',ffa=true},
 {ref='infect',name='亡者之袭'},
 {ref='arena',name='枪战对决'},
 {ref='ctf',name='夺旗'},
 {ref='grind',name='拾荒战'},
 {ref='hq',name='指挥部'},
 {ref='control',name='控制'}
})
local function mpIsFFA(ref)
 for _,m in ipairs(rawget(_G,'ProjectWZMMPModes') or {}) do
  if m.ref==ref and m.ffa then return true end
 end
 return false
end
rawset(_G,'ProjectWZMIsFFAMode',mpIsFFA)

-- Extend the original Select Mode button with local BR and Multiplayer choices.
local lab=ProjectWZMLocalCustomization
-- 拉线检测：页面在自己的 chunk 里拿不到 boot chunk 的 local Lab；挂一个只读日志引用。
if type(lab)=='table' then rawset(lab,'__lanLog',Lab.log) end
-- 上次点「选择模式」的结果（persistence 会把它恢复回来），交给诊断块写文件；读一次就清。
do local c=rawget(_G,'__labClickLog')
 if c~=nil then Lab.log('click',c) rawset(_G,'__labClickLog',nil) end end
 -- 诊断面包屑（只为本轮定位闪退）：事件进内存队列，由 __labPump 下一拍带出，
 -- 经 labjs 通道写 /sdcard/Android/media/<pkg>/labjs.txt（200 ms 批量落盘，不在泵里做 FUSE 写）。
 -- 崩了以后 labjs.txt 最后一行就是死前最后一个动作。

-- d78：把 local-settings.json 灌回 lab。旧版桥一直在写这个文件，
-- 但没有任何一方读它 —— 所以「地图/人数/画质」重启后全部回到默认。
if lab and not lab.settingsSeeded then
 lab.settingsSeeded=true
 -- 必须先把 rendererOptions 挂到 lab 上：页面里 markGfx 写的是这张表，
 -- 泵里序列化的也是 lab.rendererOptions。留着 nil 就等于「画质永远存不下来」。
 do
  local ro=rawget(_G,'ProjectWZMRendererOptions')
  if type(ro)=='table' then lab.rendererOptions=ro
  elseif type(lab.rendererOptions)~='table' then lab.rendererOptions={} end
 end
 -- 局内规则 / 战斗增益先给默认表，页面和泵都直接读它。
 lab.matchRules=lab.matchRules or {score=0,minutes=20,start=5,spawn=2,lastStand=1,armor=1,radar=1}
 lab.combat=lab.combat or {god=0,dmg=1,fire=1,move=1,ammo=0,recoil=0,freezeBots=0}
 rawset(_G,'ProjectWZMCombat',lab.combat)
 local ss=rawget(_G,'ProjectWZMSavedSettings')
 if type(ss)=='table' then
  if ss.mode=='mp' or ss.mode=='br' then lab.gameMode=ss.mode end
  -- 'br' 是旧页签：战区内容并进「基本」页后，旧存档一律归位到 basic。
  if ss.tab=='br' then ss.tab='basic' end
  if ss.tab=='map' or ss.tab=='basic' or ss.tab=='adv' or ss.tab=='match' or ss.tab=='join' or ss.tab=='download' then lab.pageTab=ss.tab end
  if type(ss.rules)=='table' then
   local r=ss.rules
   lab.matchRules={score=tonumber(r.score) or 0,minutes=tonumber(r.minutes) or 20,
     start=tonumber(r.start) or 5,spawn=tonumber(r.spawn) or 2,
     lastStand=tonumber(r.lastStand) or 1,armor=tonumber(r.armor) or 1,
     radar=tonumber(r.radar) or 1}
  end
  if type(ss.combat)=='table' then
   local c=ss.combat
   lab.combat={god=tonumber(c.god) or 0,dmg=tonumber(c.dmg) or 1,fire=tonumber(c.fire) or 1,
     move=tonumber(c.move) or 1,ammo=tonumber(c.ammo) or 0,recoil=tonumber(c.recoil) or 0,freezeBots=tonumber(c.freezeBots) or 0}
   rawset(_G,'ProjectWZMCombat',lab.combat)
  end
  if type(ss.map)=='string' and ss.map~='' then lab.selectedMap=ss.map end
  if type(ss.mpMode)=='string' and ss.mpMode~='' then lab.mpMode=ss.mpMode end
  if ss.squad==2 or ss.squad==3 or ss.squad==4 then lab.squadSize=ss.squad end
   if type(ss.difficulty)=='number' then lab.botDifficulty=ss.difficulty end
   if type(ss.brDifficulty)=='number' then lab.brDifficulty=ss.brDifficulty end
  if ss.thirdPerson~=nil then lab.thirdPerson=ss.thirdPerson and true or false end
   if tonumber(ss.thread) then lab.threadOpt = math.floor(tonumber(ss.thread) + 0.5) end
   -- 开关最后一次操作在 local-settings 的 gfx.thread（设置页写进去的）；config.sched 是
   -- 基线 labGuard 读的那份，旧版文件改名函数缺失导致它写不进去。labthr 启动时会把两者
   -- 对齐；页面先按 gfx.thread 显示，升级后第一次启动就不会仍亮着旧 config 的状态。
   if type(ss.gfx)=='table' and tonumber(ss.gfx.thread) then
    lab.threadOpt = (tonumber(ss.gfx.thread)==1) and 1 or 0
   end
   -- 无条件写：旧版只在全局为 nil 时写，UI VM 里残留旧值就永远不更新。
   rawset(_G,'ProjectWZMLabThreadSetting',tonumber(lab.threadOpt) or 0)
  if type(ss.counts)=='table' then
   lab.brCounts=lab.brCounts or {}
   for k,v in pairs(ss.counts) do if type(v)=='number' then lab.brCounts[k]=v end end
  end
  if type(ss.friendly)=='number' then lab.friendlyBots=ss.friendly end
  if type(ss.enemy)=='number' then lab.enemyBots=ss.enemy end
  -- 人机数可以为 0（两侧都为 0 由玩家明确选择）；恢复存档时不要把它改成 1。
  if type(ss.gfx)=='table' then
   local ro=rawget(_G,'ProjectWZMRendererOptions')
   if type(ro)=='table' then lab.rendererOptions=ro else lab.rendererOptions=lab.rendererOptions or {} end
   for k,v in pairs(ss.gfx) do if type(v)=='number' then lab.rendererOptions[k]=v end end
   local ts=tonumber(ss.gfx.team_side)
   if ts==0 then
    lab.sideRandom=true
    lab.side=(math.random(2)==1) and 1 or 2
   elseif ts==1 or ts==2 then
    lab.sideRandom=false
    lab.side=ts
    rawset(_G,'ProjectWZMHostTeam',ts)
   end
   rawset(_G,'ProjectWZMSavedGfx',ss.gfx)
   -- 局内 HUD 形态的权威是全局（HUD 模块每拍读它），这里从存档恢复一次。
   -- 值走通用的 i_<key> 序号（opts[1]=主机版 / opts[2]=手游版），和菜单风格那条同一个套路。
  if rawget(_G,'ProjectWZMHudConsole')==nil then
   local ih=tonumber(ss.gfx.i_hud_style) or tonumber(ss.gfx.hudConsole)
    if ih then rawset(_G,'ProjectWZMHudConsole',ih==1 and 1 or 0) end
  end
   -- 平滑同理：旧版只在大厅画质重放里写，重放早于设置加载时全局永远缺失，页面就显示默认“开”。
   local sm=tonumber(ss.gfx.smooth)
   if sm~=nil then rawset(_G,'ProjectWZMGyroSmooth',sm) end
  end
 end
end
-- 画质 dvar 必须在大厅菜单建好之后再写一次（引擎初始化渲染器时会盖掉第一遍）。
-- 只做一次，之后靠「大厅菜单重建」触发。
rawset(_G,'__labApplyGfx',function()
 local g=rawget(_G,'ProjectWZMSavedGfx')
 local ro=rawget(_G,'ProjectWZMLocalCustomization')
 ro=type(ro)=='table' and ro.rendererOptions or nil
 if type(g)~='table' and type(ro)~='table' then return 'none' end
 -- 只在这些值真的变了时重放（每个大厅 tick 都会调）：旧版用一个永久 one-shot 标志，
 -- 设置晚于第一次重放加载时（真机就是这样）画质/平滑再也不会应用。
 -- 比较的是同一批字段，只是不再拼字符串：旧版每拍 tostring 九次 + 一张九元表 + concat，
 -- 是大厅里最稳定的一处每拍分配。比较表放 _G：菜单重建时泵会把 __labGfxSigT 清掉。
 -- 取值仍然按 g or ro（改造前的签名就是这个来源），换成 s 会改变「什么时候重放」。
 local sigsrc=(g or ro)
 local prev=rawget(_G,'__labGfxSigT')
 if prev and prev.shadow==sigsrc.shadow and prev.distant==sigsrc.distant and prev.tex==sigsrc.tex
  and prev.renderPct==sigsrc.renderPct and prev.hz==sigsrc.hz and prev.smooth==sigsrc.smooth
  and prev.visual==sigsrc.game_visual_quality and prev.shadowq==sigsrc.game_shadow_quality
  and prev.fov==sigsrc.game_fov then return 'already' end
 rawset(_G,'__labGfxSigT',{shadow=sigsrc.shadow,distant=sigsrc.distant,tex=sigsrc.tex,
  renderPct=sigsrc.renderPct,hz=sigsrc.hz,smooth=sigsrc.smooth,
  visual=sigsrc.game_visual_quality,shadowq=sigsrc.game_shadow_quality,fov=sigsrc.game_fov})
 local set=Lab.fn(Dvar,'2414681ecab880f')
 if type(set)~='function' then return 'no-dvar' end
 local s=type(g)=='table' and g or ro
 if type(ro)=='table' then s=ro end
 local function d(h,v) pcall(set,h,v) end
 local SUN,SPOT='#x3531180c075033638','#x3ad42ca33a427de58'
 -- 模型细节（LOD bias）已移除：引擎默认高清，不再写这个 dvar。
 local DIST='#x35ef803571dc79f58'
 if tonumber(s.shadow) then d(SUN,s.shadow-1) d(SPOT,s.shadow-1) end
 if tonumber(s.distant) then d(DIST,s.distant) end
 local gameStatus='no-page'
 local m=Lab.pageModule()
 local apply=rawget(_G,'ProjectWZMApplyGameSettings')
 if type(apply)~='function' and type(m)=='table' then apply=m.applyGameSettings end
 if type(apply)=='function' then gameStatus=apply(s) end
 local lb=rawget(_G,'ProjectWZMLocalCustomization')
 if type(lb)=='table' then
  -- 一次性动作只排队一次：每次大厅菜单重建都重排一遍贴图/渲染比例会在主线程上
  -- 反复走 setTextureQuality + rebuildSwapchain，表现就是「进个菜单卡一下」。
  if tonumber(s.tex) and not rawget(_G,'__labTexQueued') then
   rawset(_G,'__labTexQueued',true)
   lb.pendingTextureQuality=3-tonumber(s.tex)
  end
  if tonumber(s.renderPct) and tonumber(s.renderPct)~=50 and not rawget(_G,'__labRpQueued') then
   rawset(_G,'__labRpQueued',true)
   lb.pendingRenderPct=tonumber(s.renderPct)
  end
  if tonumber(s.hz) then
   rawset(_G,'ProjectWZMSensorHz',tonumber(s.hz))
   if not rawget(_G,'__labHzQueued') then rawset(_G,'__labHzQueued',true) lb.pendingSensorHz=tonumber(s.hz) end
  end
  if tonumber(s.smooth) then rawset(_G,'ProjectWZMGyroSmooth',tonumber(s.smooth)) end
  -- 陀螺灵敏度交给游戏设置（它的滑杆本来就写引擎配置），这里不再覆盖。
  if tonumber(s.smooth) and not rawget(_G,'__labGyroQueued') then
   rawset(_G,'__labGyroQueued',true) lb.pendingGyro=true
  end
 end
 rawset(_G,'__labGfxApplyStatus',gameStatus)
 return 'applied:'..tostring(gameStatus)
end)
-- 大厅风格（PC / 手机）存在设置里；gfx 镜像只认数字，所以用一个数值键，启动时还原。
if lab and lab.uiStyle==nil then
 local ss=rawget(_G,'ProjectWZMSavedSettings')
 local g=type(ss)=='table' and ss.gfx or nil
 lab.uiStyle=(type(g)=='table' and tonumber(g.pcMenu)==1) and 'pc' or 'mobile'
end
if lab and not lab.ensureLobby then
local function api(t,h) local v=Lab.fn(t,h) if v==nil then error(h) end return v end
lab.ensureLobby=function(topArg)
local lab=ProjectWZMLocalCustomization
if not lab or not lab.autoReady then return 'waiting-local-lobby' end
-- labTickBody 已经有同一拍的栈顶：传进来就不再 GetFlowManager+GetStackTop 一次。
local top=topArg
if top==nil then
 local flow=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
 top=LUI.FlowManager.GetStackTop(flow)
end
if not top or top.name~='MainMenuMobile' or not top.menu then return 'waiting-main-menu' end
if top.opening or not top.onTop or not DataSources.frontEnd.frontend3D.isSceneRenderable:GetValue(0)then return 'waiting-settled-lobby' end
-- 大厅重建后清掉上一局残留的「正在寻找 N 名玩家」会话状态。
-- 打完一局会走桥上的清场；中途退出对局不会走，状态会留到下一局，
-- 结果第二局点退出回不到大厅。只在状态真的存在时清，平时零开销。
if not lab.healAt or os.time()-lab.healAt>=3 then
 lab.healAt=os.time()
 local ds=DataSources.frontEnd.lobby
 local mm=ds and ds.isMatchMaking
 local searched=false
 if mm then
  local o,v=pcall(function() return mm:GetValue(0) end)
  searched=(o and v) and true or false
 end
 local ms=rawget(_G,'ProjectWZMMatchStart')
 if searched and not (type(ms)=='table' and ms.phase~='idle') then
  pcall(function() MP_COMMON.StopGameLobbyAndWakePrivateParty(0) end)
  pcall(function() Lobby.ClearMatchData(0) end)
  pcall(function() Lobby.LeavePublicLobby(0) end)
 end
end
local menu=top.menu
-- 按钮已经绑过而且还挂在树上：不再每次把 200+ 节点的菜单树走一遍。
-- ensureLobby 每个 tick 都跑，这是大厅里最贵的一次遍历。
if lab.mapChoiceButton then
 local alive=false
 local btn=lab.mapChoiceButton
 if btn.getParent then local okp,par=pcall(btn.getParent,btn) alive=okp and par~=nil end
 if alive then return 'map-choice-ready:'..tostring(lab.selectedMap) end
 lab.mapChoiceButton=nil
end
local function find(e,id)
 if e.id==id then return e end
 local c=e:getFirstChild();while c do local r=find(c,id);if r then return r end;c=c:getNextSibling()end
end
local trigger=find(menu,'MobileGameModeSelected')
if not trigger then return 'waiting-map-button' end
if lab.mapChoiceButton==trigger then return 'map-choice-ready:'..tostring(lab.selectedMap)end
lab.mapChoiceButton=trigger
 lab.selectionTrigger=trigger
 rawset(_G,'ProjectWZMModeCard',trigger)
lab.selectedMap=lab.selectedMap or 'mp_mgl_escape4'
lab.mpMode=lab.mpMode or 'war'
lab.botDifficulty=lab.botDifficulty or 0
if lab.teamSize~=3 and lab.teamSize~=4 and lab.teamSize~=5 and lab.teamSize~=6 then lab.teamSize=6 end
if lab.thirdPerson==nil then lab.thirdPerson=false end
local cameraDvar='#x3feaa1fc363c63b90'
lab.setMatchPerspective=function(thirdPerson)
 local get=api(Dvar,'9e5be3b4bba4e0e')
 if get(cameraDvar)~=thirdPerson then
  api(Dvar,'2414681ecab880f')(cameraDvar,thirdPerson and 1 or 0)
 end
 if get(cameraDvar)~=thirdPerson then return false end
 lab.thirdPerson=thirdPerson
 return true
end
if lab.squadSize~=2 and lab.squadSize~=3 and lab.squadSize~=4 then lab.squadSize=2 end
local squadNames={[2]='双人',[3]='三人',[4]='四人'}
local brMaps={{ref='mp_mgl_escape4',name='重生岛'},{ref='mp_mgl_verdansk',name='佛丹斯科'}}
-- 老外 defaultLua:601-602：每张图的 BR 人机上限 / 大厅上限（含主机）。
-- 佛丹斯科停在 31 人机（32 人大厅）：老外注释记录 >~32 人起图时 GSC 子变量池耗尽 -> DEV ERROR 5225。
-- 我们这边玩家页面给的是「总人数（含自己）」，所以上限按大厅人数夹，人机数 = 总人数 - 1。
-- Rebirth 的固定投放白名单只有 16/24/32/48/64/120；50 会让 lab310FixedSquads.reset
-- 整段静默 return、config[0]=0，人机就不跳伞了。所以上限用 48，不用老外的 50。
rawset(_G,'ProjectWZMBRBots',{mp_mgl_verdansk=31,mp_mgl_escape4=48})
rawset(_G,'ProjectWZMBRLobby',{mp_mgl_verdansk=32,mp_mgl_escape4=48})
-- 老外 defaultLua:604：BR 子模式（Resurgence）在每个图上对应的字符串 dvar 值。
rawset(_G,'ProjectWZMBRResurgence',{mp_mgl_escape4='resurgence_mgl',mp_mgl_verdansk='resurgence_mgl'})
local defaultBRCounts={mp_mgl_escape4=48,mp_mgl_verdansk=32}
lab.brCounts=lab.brCounts or {}
lab.selectedBRCount=function()
 return lab.brCounts[lab.selectedMap] or defaultBRCounts[lab.selectedMap]
end
local function isMP()for _,m in ipairs(ProjectWZMMPMaps)do if m.ref==lab.selectedMap then return true end end return false end
local function refresh()
 local name=lab.selectedMap
 for _,list in ipairs({brMaps,ProjectWZMMPMaps})do for _,m in ipairs(list)do if m.ref==lab.selectedMap then name=m.name end end end
 local mode=squadNames[lab.squadSize]
 local brCount=lab.selectedBRCount()
 if brCount then mode=mode..' | '..brCount..'人' end
 -- d79：几 v 几 按实际人机数显示（我方含自己），不再固定 teamSize×2
 if isMP()then for _,m in ipairs(ProjectWZMMPModes)do if m.ref==lab.mpMode then
  mode=((tonumber(lab.friendlyBots) or 5)+1)..'v'..(tonumber(lab.enemyBots) or 6)..' | '..m.name
 end end end
 -- Nuketown has no Grind banks: fall back to TDM before the selection is committed.
 local modeOk=rawget(_G,'ProjectWZMModeOK')
 if type(modeOk)=='function' and not modeOk(lab.selectedMap,lab.mpMode) then lab.mpMode='war' end
 local t=lab.selectionTrigger
 if not t then return end
 local title=find(t,'Title');if title then title:setText(name)end
 local subtitle=find(t,'Subtitle');if subtitle then subtitle:setText(mode..' | 选择模式')end
 local realMap=rawget(_G,'ProjectWZMRealMap')
 local real=lab.selectedMap
 if type(realMap)=='function' then local okReal,r=pcall(realMap,lab.selectedMap); if okReal and type(r)=='string' then real=r end end
 if lab.selectedMap=='mp_mgl_nuketown' then real='mp_mgl_hardhat' end
 -- Selecting Nuketown changes what the Hardhat zone opens; tell the native layer before touching the map dvar.
 local wantNk=(lab.selectedMap=='mp_mgl_nuketown' and real=='mp_mgl_hardhat')
 if lab.lastNkState~=wantNk then
  if wantNk or lab.lastNkState==true then Lab.queue.push('labnk',wantNk and '1' or '0') end
  lab.lastNkState=wantNk
 end
 -- Write the dvar only when the map really changes. Nuketown transitions clear it first, then re-set after 0.8 s
 -- so the engine re-opens the zone through the swap hook; ordinary changes write once as before.
 if lab.lastMapDvar~=lab.selectedMap then
  local prev=lab.lastMapDvar
  lab.lastMapDvar=lab.selectedMap
  local dv=api(Dvar,'e3cb005036e0c0f')
  if prev=='mp_mgl_nuketown' or lab.selectedMap=='mp_mgl_nuketown' then
   pcall(dv,'#x3ef237da69bb64ef6','')
   local seq=(tonumber(lab.mapReloadSeq) or 0)+1
   lab.mapReloadSeq=seq
   local chosen,realChosen=lab.selectedMap,real
   local function resetMap()
    if lab.mapReloadSeq==seq and lab.selectedMap==chosen then pcall(dv,'#x3ef237da69bb64ef6',realChosen) end
   end
   if type(LUI.timer)=='function' then pcall(LUI.timer,0.8,resetMap) else resetMap() end
  else
   dv('#x3ef237da69bb64ef6',real)
  end
 end
 -- 选中佛丹斯科就补触发一次 CDN 下载（函数内部 60 秒节流）。
 if lab.ensureVerdansk and lab.selectedMap=='mp_mgl_verdansk' then pcall(lab.ensureVerdansk) end
end
-- ===== 原生选择页（菜单栈里的一页，不是 overlay） =====
-- 页面源码随包内嵌，启动时写到 files/lab_modeselect.lua，这里 loadfile 注册。
-- 打开/关闭都必须走下一帧（immediate=false）：button_action 的调用栈里同步
-- 改菜单栈会把引擎的 UI 状态机锁死（点返回没反应就是这么来的）。
lab.refreshSelection=refresh
local function labPageModule()
 -- 页面模块只有一个加载器（Lab.pageModule，boot_lobby）：这里只多要一条 .build。
 -- 两份 loadstring 各自缓存同一个 _G.ProjectWZMPageModule，迟早分叉。
 local mod=Lab.pageModule()
 if type(mod)=='table' and type(mod.build)=='function' then return mod end
 return nil
end
local PAGE_NAME='labmodeselect'
rawset(_G,'ProjectWZMPageName',PAGE_NAME)
lab.openSelectionPage=function()
 local mod=labPageModule()
 if not mod then
  -- 页面文件还没就绪（写盘是延后的）：短延时自动重试，最多 6 次
  local n=rawget(_G,'ProjectWZMPageRetry') or 0
  if n<6 and type(LUI.timer)=='function' then
   rawset(_G,'ProjectWZMPageRetry',n+1)
   pcall(LUI.timer,0.35,function() pcall(lab.openSelectionPage) end)
  end
  return 'page-module-missing'
 end
 rawset(_G,'ProjectWZMPageRetry',0)
 pcall(MenuBuilder.registerType,PAGE_NAME,mod.build)
 if not MenuBuilder.IsTypeRegistered(PAGE_NAME) then return 'page-register-failed' end
 FenceGroups[PAGE_NAME]=nil          -- 空表会卡在 fenced=true，必须 nil
 local ok,err=pcall(LUI.FlowManager.RequestAddMenu,PAGE_NAME,false,false,0)
 if not ok then return 'page-open-failed:'..tostring(err) end
 return 'page-opened'
end
local CRASH_PAGE='labcrashlog'
rawset(_G,'ProjectWZMCrashPageName',CRASH_PAGE)
lab.openCrashPage=function()
 local mod=labPageModule()
 if not mod or type(mod.buildCrash)~='function' then return 'crash-page-missing' end
 pcall(MenuBuilder.registerType,CRASH_PAGE,mod.buildCrash)
 if not MenuBuilder.IsTypeRegistered(CRASH_PAGE) then return 'crash-register-failed' end
 FenceGroups[CRASH_PAGE]=nil
 local ok,err=pcall(LUI.FlowManager.RequestAddMenu,CRASH_PAGE,false,false,0)
 if not ok then return 'crash-open-failed:'..tostring(err) end
 return 'crash-opened'
end
local function openSelectionPage()
 -- 去抖：页面已经开着、或刚绑定（引擎在按钮状态变化时也会派发事件）就忽略
 local fm=LUI.FlowManager
 local et=fm.GetStackTop(fm.GetFlowManager(LUI.primaryRoot))
 if et and et.name=='labmodeselect' then return true end
 -- 去抖用时间，不用 beat：beat 依赖引擎的 root:Wait 定时器，那个定时器一停 __labBeatCount 就冻住，
 -- 于是 bb-__labBindBeat 恒为 0 → 每次点击都被当成「刚绑定」吞掉（表现就是「点选择模式没反应」）。
 local now=os.time()
 if now-(rawget(_G,'__labOpenAt') or -99)<1 then return true end
 rawset(_G,'__labOpenAt',now)
 local ok,res=pcall(lab.openSelectionPage)
 if ok then res=tostring(res) else res='page-error:'..tostring(res) end
 if res~='page-opened' then
  rawset(_G,'ProjectWZMPageError',res..' @ '..tostring(debug.traceback('',2)):sub(1,400))
  Lab.log('sel',res)                        -- 由泵带到 state.json 的 r，出包后 adb 直接读
 end
 return true
end
-- 4.2: 两个事件都要绑。引擎把这张卡当「禁用态」处理，
-- 只绑 button_action 会出现「点了没反应」；绑 disable 又会被状态变化
-- 触发一次自动打开，所以在 openSelectionPage 里用 beat 做去抖。
trigger:SetButtonDisabled(false)
trigger:registerEventHandler('button_action',openSelectionPage)
trigger:registerEventHandler('button_action_disable',openSelectionPage)
rawset(_G,'__labBindBeat',rawget(_G,'__labBeatCount') or 0)
refresh()
pcall(__labHookTick)
return 'map-choice-ready:'..tostring(lab.selectedMap)
end
end
if lab then
 local lobbyOk,lobbyState=pcall(lab.ensureLobby)
 if not lobbyOk then lobbyState='lobby-error:'..tostring(lobbyState) end
 rawset(_G,'__labLobbyState',lobbyState)
end
end)
-- 佛丹斯科是可选 CDN 大包：原版由商店 UI 触发下载，本地对局绕过商店，这里自己触发。
-- 只查包状态、只触发下载：已装/正在下载（status 1/2）不动，60 秒内不重复查。
if lab then
 lab.ensureVerdansk=function()
  local l=rawget(_G,'ProjectWZMLocalCustomization')
  if not l or l.selectedMap~='mp_mgl_verdansk' then return end
  local now=os.time()
  if (l.verdanskAt or 0)>now-60 then return end
  l.verdanskAt=now
  local cdni=rawget(_G,'CDNI')
  if type(cdni)~='table' then return end
  local list,down
  for k,v in pairs(cdni) do
   local s=tostring(k)
   if s:find('54a1c71f3a918166',1,true) then list=v end
   if s:find('d405c27a630cef14',1,true) then down=v end
  end
  if type(list)~='function' then return end
  local ok,packs=pcall(list)
  if not ok or type(packs)~='table' then return end
  for _,pack in ipairs(packs) do
   if pack.type==4 and tostring(pack.map):find('43f09a1075a2731e',1,true) then
    if type(down)=='function' and pack.status~=5 and pack.status~=1 and pack.status~=2 then pcall(down,pack.index,0) end
    return
   end
  end
 end
 if lab.mapChoiceButton and lab.selectedMap=='mp_mgl_verdansk' then pcall(lab.ensureVerdansk) end
end
-- 下载页要的包状态：只读 CDNI 的包列表，不在泵里触发下载。
if lab then
 local VERDANSK='43f09a1075a2731e'
 local function cdnApi(tag)
  local cdni=rawget(_G,'CDNI')
  if type(cdni)~='table' then return nil end
  local fn=Lab.fn(cdni,tag)
  if type(fn)~='function' then return nil end
  local ok,v=pcall(fn)
  if not ok then return nil end
  return v
 end
 local function packState(s)
  if s==5 then return 'installed' end
  if s==1 then return 'downloading' end
  if s==2 then return 'pending' end
  return 'missing'
 end
 rawset(_G,'ProjectWZMCdnRefresh',function()
  local st={}
  local packs=cdnApi('54a1c71f3a918166')
  if type(packs)=='table' then
   for _,p in ipairs(packs) do
    if p.type==4 and tostring(p.map):find(VERDANSK,1,true) then st.mp_mgl_verdansk=packState(p.status) end
   end
  end
  rawset(_G,'ProjectWZMCdnState',st)
  return st
 end)
 rawset(_G,'ProjectWZMCdnRequest',function(ref)
  if ref~='mp_mgl_verdansk' then return 'unsupported' end
  local packs=cdnApi('54a1c71f3a918166')
  local down=cdnApi('d405c27a630cef14')
  if type(packs)~='table' or type(down)~='function' then return 'no-cdni' end
  for _,p in ipairs(packs) do
   if p.type==4 and tostring(p.map):find(VERDANSK,1,true) then
    if p.status~=5 and p.status~=1 and p.status~=2 then pcall(down,p.index,0) end
    return 'requested'
   end
  end
  return 'not-found'
 end)
end
-- 启动页资源页：内容包状态 / 下载控制，以及高清资源串流开关的持久化和生效。
-- CDNI 的状态查询只在大厅菜单稳定 6 秒后做（老外 G.lnContent 的约束：splash_screens
-- 或 MainMenuMobile 最初几秒调用 CDNI 原生会访问空指针）；页面关闭后活性由 harness
-- 置 ProjectWZMResActive=false，不再轮询。状态压缩成一行 JSON 交给 harness 的泵读走。
do
 local RES=rawget(_G,'__labWzmRes')
 if type(RES)~='table' then
  RES={contentJson='null',contentDone=false,contentAt=nil,lastJson='',menuSince=nil,prefetchMd=nil}
  rawset(_G,'__labWzmRes',RES)
 end
 local function mdNow()
  local lb=rawget(_G,'ProjectWZMLocalCustomization')
  local ro=type(lb)=='table' and lb.rendererOptions
  if type(ro)=='table' and tonumber(ro.map_detail_dl)==0 then return 0 end
  return 1
 end
 RES.md=mdNow()
 rawset(_G,'ProjectWZMResJson','{"content":null,"menu":false,"set":{"map_detail_dl":"'..RES.md..'"}}')
 local function resContentQuery()
  local C=rawget(_G,'CDNI')
  if type(C)~='table' then return nil end
  local list=Lab.fn(C,'54a1c71f3a918166')
  if type(list)~='function' then return nil end
  local ok,p=pcall(list)
  if not ok or type(p)~='table' then return nil end
  local s={tot=0,got=0,missing=0,busy=0,paused=0,n=0}
  for _,k in ipairs(p) do
   if k.type==1 or k.type==2 or k.type==4 then
    s.n=s.n+1
    s.tot=s.tot+(tonumber(k.totalSize) or 0)
    s.got=s.got+(tonumber(k.downloadedSize) or 0)
    if k.status==0 then s.missing=s.missing+1
    elseif k.status==3 then s.paused=s.paused+1
    elseif k.status~=5 then s.busy=s.busy+1 end
   end
  end
  local free=Lab.fn(C,'23fc63ed12ab701d')
  if type(free)=='function' then local okf,v=pcall(free) if okf then s.free=tonumber(v) end end
  return s
 end
 local function resContentAction(start)
  local C=rawget(_G,'CDNI')
  if type(C)~='table' then return end
  local list=Lab.fn(C,'54a1c71f3a918166')
  if type(list)~='function' then return end
  local ok,p=pcall(list)
  if not ok or type(p)~='table' then return end
  local dl=start and Lab.fn(C,'d405c27a630cef14') or nil
  local pause=(not start) and Lab.fn(C,'eaa122ad0637573f') or nil
  if type(dl)~='function' and type(pause)~='function' then return end
  for _,k in ipairs(p) do
   if k.type==1 or k.type==2 or k.type==4 then
    if start then
     if type(dl)=='function' and (k.status==0 or k.status==3) then pcall(dl,k.index,0) end
    else
     if type(pause)=='function' and k.status~=0 and k.status~=3 and k.status~=5 then pcall(pause,k.index) end
    end
   end
  end
  RES.contentAt=nil
  RES.contentDone=false
 end
 local function resApplyPrefetch(want)
  local pf=rawget(_G,'Prefetch')
  if type(pf)~='table' then return end
  local lb=rawget(_G,'ProjectWZMLocalCustomization')
  if type(lb)~='table' or not lb.streamingInitialized then return end
  local f=Lab.fn(pf,want and '9b55c27cd76b4eea' or '49c3daa7c502684d')
  if type(f)~='function' then return end
  if pcall(f,'mainHub') then RES.prefetchMd=want and 1 or 0 end
 end
 local function resMenuStable()
  local ok,top=Lab.top()
  if not (ok and top and top.name=='MainMenuMobile') then RES.menuSince=nil return false end
  local now=os.time()
  if not RES.menuSince then RES.menuSince=now end
  return now-RES.menuSince>=6
 end
 local function resTick()
  local stable=resMenuStable()
  local cmd=rawget(_G,'ProjectWZMResCmd')
  if type(cmd)=='string' and cmd~='' then
   rawset(_G,'ProjectWZMResCmd',nil)
   local lb=rawget(_G,'ProjectWZMLocalCustomization')
   if cmd=='content:download' or cmd=='content:pause' then
    if stable then resContentAction(cmd=='content:download') else RES.pendingContent=cmd end
   else
    local md=cmd:match('^set:map_detail_dl:([01])$')
    if md and type(lb)=='table' then
     if type(lb.rendererOptions)~='table' then lb.rendererOptions={} end
     local nv=(md=='0') and 0 or 1
     if tonumber(lb.rendererOptions.map_detail_dl)~=nv then
      lb.rendererOptions.map_detail_dl=nv
      lb.pendingSettings=true
      Lab.cache.mark('settings')
     end
    else
     local nm=cmd:match('^name:(.*)$')
     if nm then
      nm=Lab.cleanName(nm)
      if nm~='' then
       rawset(_G,'ProjectWZMLabPlayerName',nm)
       if type(lb)=='table' then lb.pendingName=nm end
      end
     end
    end
   end
  end
  if RES.pendingContent and stable then
   local pc=RES.pendingContent RES.pendingContent=nil
   resContentAction(pc=='content:download')
  end
  local md=mdNow(); RES.md=md
  if RES.prefetchMd~=md then resApplyPrefetch(md==1) end
  local active=rawget(_G,'ProjectWZMResActive')==true
  if active and stable then
   local now=os.time()
   if RES.contentAt==nil or (not RES.contentDone and now-RES.contentAt>=10) then
    RES.contentAt=now
    local s=resContentQuery()
    if s then
     RES.contentJson='{"tot":'..s.tot..',"got":'..s.got..',"missing":'..s.missing..
      ',"busy":'..s.busy..',"paused":'..s.paused..',"n":'..s.n..
      (s.free and (',"free":'..s.free) or '')..'}'
     RES.contentDone=(s.missing+s.paused+s.busy==0)
    end
   end
  end
  -- 名字是所有改名入口共享的状态：页面拿它回填输入框，高级设置页的修改也会回到启动页。
  -- 每拍都会走到这里：只有名字原文变了才重跑 cleanName 的逐字节扫描；JSON 也按字段
  -- 签名增量重建，避免稳态每拍都拼一次字符串再丢给垃圾回收。
  local rawName=rawget(_G,'ProjectWZMLabPlayerName') or ''
  if RES.nameRaw~=rawName then RES.nameRaw=rawName RES.nameClean=Lab.cleanName(rawName) end
  local nm=RES.nameClean or ''
  local stableS=stable and 'true' or 'false'
  if RES.sigContent~=RES.contentJson or RES.sigStable~=stableS or RES.sigNm~=nm or RES.sigMd~=md then
   RES.sigContent=RES.contentJson RES.sigStable=stableS RES.sigNm=nm RES.sigMd=md
   local json='{"content":'..RES.contentJson..',"menu":'..stableS..
    ',"name":"'..nm..'","set":{"map_detail_dl":"'..md..'"}}'
   RES.lastJson=json
   rawset(_G,'ProjectWZMResJson',json)
  end
 end
 Lab.tick.add('wzm-resource',resTick)
end
-- Upstream 202612242334 [brshop]: the touch buy station asks tab 0 only; empty -> retry with every tab.
do
 local function brShopTick()
  local K=rawget(_G,'BR_MOBILE_ARMORY_KIOSK')
  if type(K)=='table' and type(K.GetKioskItemsListOrdered)=='function' and not rawget(K,'wzmShopWrapped') then
   local orig=K.GetKioskItemsListOrdered
   K.wzmShopWrapped=true
   K.GetKioskItemsListOrdered=function(c,opts,...)
    local r=orig(c,opts,...)
    if type(opts)=='table' and not opts.includeAllTabs and type(r)=='table' and #r==0 then
     opts.includeAllTabs=true
     local ok,all=pcall(orig,c,opts,...)
     opts.includeAllTabs=false
     if ok and type(all)=='table' then return all end
    end
    return r
   end
  end
 end
 Lab.tick.add('br-shop',brShopTick)
end
do local unused=(function()
local lab=ProjectWZMLocalCustomization
if not lab or not lab.mapChoiceButton then return "waiting-map-picker" end
if lab.matchInstalled then return "match-handler-ready" end
local state={phase="idle"}
-- 老外 defaultLua:716-720：取消。还没起图（state.started 未置）之前都能取消；
-- 一旦开始加载地图就不能取消（和「PC 大厅 CANCEL 只在 hosting/create/start 有效」同义）。
state.cancel=function()
 if state.phase=="idle" or state.started then return false end
 state.phase="idle";state.sawGame=false;state.error=nil;state.startedAt=nil
 return true
end
rawset(_G,"ProjectWZMMatchStart",state)
local function n(t,h)
 -- 原生函数按哈希前缀取：走 core 的缓存，命中后不再 pairs 全表 + tostring 每个键。
 -- 取不到仍然抛，调用方看到的行为与改造前一致。
 local v=Lab.fn(t,h)
 if v==nil then error("Missing match binding "..h) end
 return v
end

-- 阵营：BotTeams.Friendly = team 2（特别小组/SpecGru），BotTeams.Enemy = team 1（战术核心/KorTac）。
-- 起图时主机落哪一边由 party 决定，不指定就随机 —— 落在 team 1 时「我方 4 / 敌方 5」会变成
-- 6v4（我方那 4 个人机跟着去了对面）。RC39 参考包用引擎自己的控制台命令 party_requestTeam
-- 把主机钉在一边；这里同样钉 team 2，人数再按队伍编号写，随机性从这条路径上消掉。
local HOST_TEAM=2
local function pinHostTeam(team)
 team=tonumber(team) or HOST_TEAM
 if team~=1 and team~=2 then team=HOST_TEAM end
 local ok,err=pcall(n(Engine,"b81a5136c5503e4"),"party_requestTeam "..team,0)
 rawset(_G,'ProjectWZMHostTeam',team)
 return ok,err
end
rawset(_G,'__labPinHostTeam',pinHostTeam)

 local function assignBots(mine,theirs,team)
 team=tonumber(team) or tonumber(lab.side) or tonumber(rawget(_G,'ProjectWZMHostTeam')) or HOST_TEAM
 local ffa=mpIsFFA(state.mode)
 local pinned,pinErr=false,nil
 if not ffa then pinned,pinErr=pinHostTeam(team) end
 -- 4.5：直接按「我方人机数 / 敌方人机数」两个数字摆，不再从 teamSize 反推。
 -- 旧版把 teamSize 换成 bn-1 / bn，而主机人数上限（#x3818c699a5caaee4f）
 -- 又按 teamSize*2 写，两处叠加的结果就是：滑杆设 3/4，进游戏仍然是 6v6 / 5v7。
 mine=tonumber(mine) or 5
 theirs=tonumber(theirs) or 6
 if mine<0 then mine=0 elseif mine>15 then mine=15 end
 if theirs<0 then theirs=0 elseif theirs>15 then theirs=15 end
 local setCount=n(Lobby,"e91bda4a0c29fab")
 local setSkill=n(Lobby,"398f97ff7edb8b4")
 -- 阵营已由 pinHostTeam 钉住，人数按队伍编号写。
 -- 玩家在哪一边，哪一边就拿「我方」人数；对面拿「敌方」人数。
 local f,e=mine,theirs
 if ffa then f,e=0,0 elseif team~=2 then f,e=theirs,mine end
 local total=ffa and (mine+theirs) or 0
 local ok=pcall(function()
  setCount(Lobby.BotTeams.FFA,total)
  setCount(Lobby.BotTeams.Friendly,f)
  setCount(Lobby.BotTeams.Enemy,e)
  -- 引擎档位只有 0..3（老外 defaultLua:905-906 一律 min(d,3)），超出的不往里写。
  local d=math.min(tonumber(state.difficulty) or 0,3)
  if ffa then setSkill(Lobby.BotTeams.FFA,d) end
  setSkill(Lobby.BotTeams.Friendly,d)
  setSkill(Lobby.BotTeams.Enemy,d)
 end)
 state.botPlan={host=team,mine=mine,theirs=theirs,friendly=f,enemy=e,ffa=ffa,ok=ok,pinned=pinned}
 return "bots:team="..team..":mine="..mine.."/theirs="..theirs..":ffa="..tostring(ffa)..":pin="..tostring(pinned)..(pinErr and ("/"..tostring(pinErr)) or "")
end
rawset(_G,'ProjectWZMBotAssign',assignBots)
local function assignBrBots(total)
 -- 4.3: 大逃杀人机。total = 总人数（含自己）。
 -- 注意：参数绝对不能叫 n —— 外层 n(t,h) 是查表函数，被同名参数遮蔽后
 -- 这里会变成"调用数字"，把整个开局流程打断（d44 就是这样变成 0 人机的）。
 total=tonumber(total) or 48
 if total<2 then total=2 elseif total>128 then total=128 end
 local bots=total-1
 -- 老外 defaultLua:601：每张图的人机上限（佛丹斯科 31 / 重生岛 48）。页面/存档给大了就夹回来。
 local cap=(rawget(_G,'ProjectWZMBRBots') or {})[state.map]
 if cap and bots>cap then bots=cap end
 local setCount=n(Lobby,"e91bda4a0c29fab")
 -- 老外 defaultLua:877：BR 写进引擎的是 min(brDifficulty,3) —— ELITE 只给原生导演，不给引擎。
 local skill=tonumber(state.brDifficulty) or tonumber(state.difficulty) or 0
 if skill<0 then skill=0 elseif skill>3 then skill=3 end
 local ok=pcall(function()
  setCount(Lobby.BotTeams.Friendly,0)
  setCount(Lobby.BotTeams.Enemy,0)
  setCount(Lobby.BotTeams.FFA,bots)
  n(Lobby,"398f97ff7edb8b4")(Lobby.BotTeams.FFA,skill)
  -- 保持原来的主机人数写入：这个 dvar 是 bool，写数字等价于置位，
  -- 但它确实是本地私人大厅能起来的一环，先不动。
  n(Dvar,"2414681ecab880f")("#x3818c699a5caaee4f",bots+1)
 end)
 state.brPlan={bots=bots,skill=skill,ok=ok}
 return "brbots:"..bots.."/"..skill
end
rawset(_G,'ProjectWZMBrAssign',assignBrBots)
-- 私人大厅规则配方：5.0-Beta2 及更早的包都不写（不调 SetupMatchRulesRecipe、
-- 不写 privateRecipe / gameType），起图由引擎按大厅默认配方走，重生岛能正常加载。
-- d79b 按 libgame 里的 mgl_private_br_mini_* 名字补过一次，实测起图 20 秒后
-- 引擎报 DEV ERROR 10609、随后在错误路径里空指针崩溃（进不了图）。回到旧行为。
-- 局域网加入前必须先摆好本地档与 SystemLink dvar，否则引擎按在线会话处理，
-- 加入会直接失败（参考包同样是先 ensureSystemLinkReady 再 scan/join）。
rawset(_G,"ProjectWZMSystemLinkReady",function()
 local ok,err=pcall(function()
  ProjectWZMSetLocalMode()
  Lobby.SetupSystemLinkDvars()
  n(Engine,"b81a5136c5503e4")(CoD.GetMPSystemLinkCfg(),0)
  n(Social,"4cffbe37f5e69bb")(0,"SystemLinkMenu PostLoadFunc")
 end)
 return ok,err
end)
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
    if pack.status>=3 and (tot==0 or got==0 or got>=tot*0.999) then installed=true end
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
 state.startedAt=os.time();state.started=nil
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
rawset(_G,"ProjectWZMMatchTick",function()
 -- 老外 defaultLua:768-774：局内探测必须放在最前面 —— 局内根本没有 MainMenuMobile 栈顶，
 -- 放到下面那句 return 之后就永远看不到「已经进过局」，赛后复位也就永远不会发生。
 -- 进过局又回到前厅 = 这一局结束（打完或中途退出）：状态机回 idle，
 -- 否则 start() 开头的 phase~="idle" 会让「开始游戏」再也点不动。
 local inGame=false
 pcall(function() inGame=CONDITIONS.InGame() and true or false end)
 if inGame and state.phase~="idle" then state.sawGame=true end
 if state.sawGame and not inGame and (state.phase=="loading" or state.phase=="error") then
  state.phase="idle";state.sawGame=false;state.button=nil;state.error=nil;state.startedAt=nil;state.started=nil
  local stopTraining=rawget(_G,'ProjectWZMTrainingStop')
  if type(stopTraining)=='function' then pcall(stopTraining) end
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
 -- 兜底只针对「按了开始、但一局都没进过」（起图失败/被引擎弹回大厅），20 s 后解锁按钮。
 -- 进过局的走上面的 sawGame 分支，这里绝不插手 —— 旧版是无条件 20 s，会把正在
 -- 加载的一局也重置成 idle，于是出现「点两次开两局」。
 if not state.sawGame and state.phase~="idle" and state.startedAt and (os.time()-state.startedAt)>20 then
  state.phase="idle" state.button=nil state.startedAt=nil state.started=nil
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
  return "local-play:rules-applied"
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
   ex('xstartprivateparty',0)
   -- RC64 notes：STOP HOSTING 会把大厅上限留成私人厅默认值；每次重开主机显式恢复局域网 16 人容量。
   n(Dvar,'2414681ecab880f')('#x3818c699a5caaee4f',16)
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
  local ready=DataSources.frontEnd.frontend3D.isSceneRenderable:GetValue(0)
  -- 3D 场景只在菜单真正回到前台时建一次；重复建会把渲染对象挂在已释放节点上
  if top and top.menu and top.onTop and not top.opening and ready and top.name=='MainMenuMobile' then
   if lab.lastVisibleMenu~=top.menu then
    pcall(MainMenuMobileUtils.Set3DScene,top.menu,0)
    pcall(MainMenuMobileUtils.DisplayMainOperators,top.menu,0)
    lab.lastVisibleMenu=top.menu
   end
   if lab.pendingPreviewRefresh then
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
local function Lab_LobbyInit()
 if Lab.nf then return end
 Lab.nf={on=true}                                 -- gfx.lua:1250
 Lab.nf.pins=setmetatable({},{__mode='k'})        -- gfx.lua:1253
end
-- gfx.lua:1237-1241：只在大厅布局里用，不扫整棵树
local function findId(w,id,d)
 d=d or 0 if d>12 or not w then return nil end
 local c=w:getFirstChild()
 while c do if c.id==id then return c end local x=findId(c,id,d+1) if x then return x end c=c:getNextSibling() end
end
function Lab.nfPin(w,tag)                         -- gfx.lua:1256-1274
 if not w or Lab.nf.on==false then return false end
 if w._wzmPin then return true end
 return (pcall(function()
  if not w._wzmPinW then
   local base=w.SetAlpha
   if type(base)~='function' then error('no SetAlpha') end
   w.SetAlpha=function(self,a,...) if self._wzmPin then self._wzmPinA=a return base(self,0,...) end return base(self,a,...) end
   local lb=w.setAlpha
   if type(lb)=='function' and lb~=base then
    w.setAlpha=function(self,a,...) if self._wzmPin then self._wzmPinA=a return lb(self,0,...) end return lb(self,a,...) end
   end
   w._wzmPinW=true
  end
  local a=1 pcall(function() a=w:GetAlpha() end)
  w:SetAlpha(0)   -- (not pinned yet: straight through)
  w._wzmPinA=a;w._wzmPin=tag or '?';Lab.nf.pins[w]=true
 end))
end
-- a: the alpha to give back (default: the last one the game asked for, or the one it had when pinned)
function Lab.nfUnpin(w,tag,a)                     -- gfx.lua:1276-1281
 if not w or not w._wzmPin or (tag and w._wzmPin~=tag) then return end
 w._wzmPin=nil;Lab.nf.pins[w]=nil
 local v=a if v==nil then v=w._wzmPinA end if v==nil then v=1 end
 pcall(w.SetAlpha,w,v)
end
function Lab.nfUnpinTag(tag) local l={} for w in pairs(Lab.nf.pins) do if w._wzmPin==tag then l[#l+1]=w end end for _,w in ipairs(l) do Lab.nfUnpin(w,tag) end end   -- gfx.lua:1282
function Lab.nfUnpinAll() local l={} for w in pairs(Lab.nf.pins) do l[#l+1]=w end for _,w in ipairs(l) do Lab.nfUnpin(w) end end   -- gfx.lua:1283
-- hide a game widget (alpha only; input is up to the caller) and keep it hidden
function Lab.nfHide(w,tag)                        -- gfx.lua:1285-1293
 if not w or not w.GetAlpha then return end
 local ok,a=pcall(w.GetAlpha,w)
 local vis=ok and a and a~=0
 w._wzmNfSeen=true
 if Lab.nf.on~=false and not w._wzmPin and Lab.nfPin(w,tag) then return end   -- (the pin takes it to 0 and keeps its alpha)
 if vis then pcall(w.SetAlpha,w,0) end
end
local function hideW(w)                           -- gfx.lua:1315-1323
 if not w then return end
 Lab.nfHide(w,'hub')
 if w._wzmHidden then return end
 w._wzmHidden=true
 for _,f in ipairs({{'SetHandleMouseTree',false},{'SetHandleTouchTree',false},{'SetHandleMouse',false},{'SetFocusable',false}}) do
  if w[f[1]] then pcall(w[f[1]],w,f[2]) end
 end
end
-- 页面模块：源码内嵌在引导体里（ProjectWZMPageSource），第一次用到时编译一次，之后缓存。
-- 选项页 / 本地对局页 / 大厅卡片入口都走这一个，不再各写一份 loadstring。
function Lab.pageModule()
 local m=rawget(_G,'ProjectWZMPageModule')
 if type(m)=='table' then return m end
 local src=rawget(_G,'ProjectWZMPageSource')
 if type(src)~='string' then return nil end
 local f=loadstring(src)
 if not f then return nil end
 local ok,mod=pcall(f)
 if not ok or type(mod)~='table' then return nil end
 rawset(_G,'ProjectWZMPageModule',mod)
 return mod
end
function Lab.hideHub(top)                         -- gfx.lua:1311-1327
 local L=top and top.menu and top.menu.MobileMainHubLayout
 if not L then return end
 local P=L.MobilePlayPanel
 if P then hideW(P.MobilePartyWidget);hideW(P.MobilePrivateMatchLobbyButton);hideW(P.MobileMainHubCarousel) end
 -- the tabs themselves stay visible (the navigator moves GEAR UP up into the place of tabs it sees as hidden): only
 -- their contents are hidden (focus animations can bring them back), and they take no input
 local nav=findId(L.MobileMainHubBottomLeftMenuStack,'tabNavigator')
 if nav then for _,id in ipairs({'tab0','tab1','tab2'}) do local t=findId(nav,id,10)
  if t then
   -- 页签只隐藏内容，不给它注册输入拦截（同上：跨 VM 悬空回调是回大厅闪退的来源）。
   local c=t:getFirstChild() while c do Lab.nfHide(c,'hubtab') c=c:getNextSibling() end
  end end end
end

-- ============================================================================
-- 局内 HUD 形态：主机版（MW2 / console）vs 手游版 —— 老外 gfx.lua:2679-2756 的 HUD 部分原文搬过来。
--   证据（static，老外注释原文）：这版引擎里还带着主机的 MP HUD（LUI.MPHUD：小地图 / 罗盘 /
--   武器弹药 / perks / 血条…），但 LUI.HudManager.CreateHud 在 CONDITIONS.IsTouchEnabled() 为 true 时
--   会选手游的触摸 HUD（MobileVirtualGamepad）。所以只在「它建 HUD 的这一下」把 IsTouchEnabled
--   当成 false（菜单输入完全不受影响），一局只重建一次 HUD。
--   战区分支：引擎没带主机版 BR HUD（LUI.BRHUD），所以退回手游 BR HUD，但按主机版排版：
--   小地图左上（区时在下面）、战况在旁边、队伍列表在小地图下方、击杀信息左下、护甲/血量左下；
--   罗盘 / 武器弹药 / 装备保持原位。麦克风和暂停触摸键藏掉（主机版用 Esc/Start）。
--   位置是 1080p 单位（左上原点），引擎把控件挪回去时每拍重新贴一次。
--   未在 3.10 国服做 runtime 验证：默认关（ProjectWZMHudConsole=0），设置页点开才装。
-- ============================================================================
local LabHud = { on = false, built = nil, calm = 0, noConsole = nil, fails = 0, layoutDone = false }

-- {控件 id, 左边, 上边（缩放后的左上角；nil = 位置不动）, 缩放}
LabHud.layout = {
  { 'BRMinimapWrapper', 18, 14, 0.75 }, { 'BRMatchStatusInfoWrapper', 330, 18, 0.8 },
  { 'MissionTrackerWrapper', 330, 58, 0.8 }, { 'TeamHealthBarContainerWrapper', 14, 330, 0.8 },
  { 'ObituaryWrapper', 14, 610, 0.8 }, { 'ArmorHealthWrapper', 18, 1046, 0.7 },
  { 'CompassWrapper', nil, nil, 0.8 }, { 'EquipmentAreaWrapper', nil, nil, 0.85 },
  { 'AmmoCounterWrapper', nil, nil, 0.85 },
}
LabHud.hide = { 'MicrophoneButtonWrapper', 'PauseButtonWrapper' }

function LabHud.want()
  return tonumber(rawget(_G, 'ProjectWZMHudConsole')) == 1
end

-- 战区分支排版。返回 true = 认出了 BR HUD（顺便说明引擎没给主机版 BR HUD，只有排版可改）。
local function brFind(e, id, d)
  if d > 3 or not e then return nil end
  if tostring(e.id) == id then return e end
  local c = e:getFirstChild()
  while c do
    local r = brFind(c, id, d + 1)
    if r then return r end
    c = c:getNextSibling()
  end
  return nil
end

function LabHud.brLayout(root)
  -- 同一 HUD root 的子树不会每拍变化：第一次找到 BRMinimapWrapper 后缓存 kids 表；
  -- 重建 HUD 会换 root，Key 自然失效（同时 tick 里也显式清一次）。
  local kids = LabHud.brKids
  if not kids or LabHud.brKidsRoot ~= root then
    local fs = root and root.static and root.static.fullscreen
    if not fs then fs = root and brFind(root, 'fullscreen', 0) end
    if not fs then return false end
    local m = {}
    local c = fs:getFirstChild()
    while c do
      local id = tostring(c.id)
      if m[id] == nil then m[id] = c end
      c = c:getNextSibling()
    end
    if m.BRMinimapWrapper == nil then return false end
    LabHud.brKidsRoot, LabHud.brKids = root, m
    kids = m
  end
  local PR = LUI.primaryRoot
  if not PR then return false end
  local ok, _, _, RW, RH = pcall(PR.getRect, PR)
  if not ok or not RH or RH <= 0 then return false end
  local k = RH / 1080
  local vw = RW / k
  for _, p in ipairs(LabHud.layout) do
    local e = kids[p[1]]
    if e then
      local sc = p[4] or 1
      -- SetScale(d)：按中心放大 1+d。只写一次，之后不再碰。
      if e._wzmScale ~= sc and e.SetScale then pcall(e.SetScale, e, sc - 1) e._wzmScale = sc end
      if p[2] then
        local ok2, x1, y1, x2, y2 = pcall(e.getRect, e)   -- getRect 是没缩放的框
        if ok2 and x1 then
          local w, h = (x2 - x1) / k, (y2 - y1) / k
          local wl, wt = p[2] + w * sc / 2 - w / 2, p[3] + h * sc / 2 - h / 2
          if math.abs(x1 / k - wl) > 2 or math.abs(y1 / k - wt) > 2 then
            local l, t = wl - vw / 2, wt - 540
            pcall(e.SetAnchorsAndPosition, e, 0.5, 0.5, 0.5, 0.5, l * _1080p, (l + w) * _1080p, t * _1080p, (t + h) * _1080p)
          end
        end
      end
    end
  end
  for _, id in ipairs(LabHud.hide) do
    local e = kids[id]
    if e then Lab.nfHide(e, 'brhud') end
  end
  return true
end

-- CreateHud 只包一次。只在这一个调用期间把 IsTouchEnabled 当 false，之后原样恢复。
function LabHud.install()
  local lui = rawget(_G, 'LUI')
  local HM = type(lui) == 'table' and lui.HudManager or nil
  if type(HM) ~= 'table' or type(HM.CreateHud) ~= 'function' then return false end
  if rawget(HM, '_labCreate') then return true end
  local orig = HM.CreateHud
  rawset(HM, '_labCreate', orig)
  HM.CreateHud = function(...)
    if not LabHud.want() then return orig(...) end
    local C = rawget(_G, 'CONDITIONS')
    if type(C) ~= 'table' or type(C.IsTouchEnabled) ~= 'function' then return orig(...) end
    local touch = C.IsTouchEnabled
    C.IsTouchEnabled = function() return false end
    local r = { pcall(orig, ...) }
    C.IsTouchEnabled = touch
    if not r[1] then
      -- 这个模式没有主机 HUD（BR 就是这种）：退回手游 HUD，把原因留档。
      LabHud.noConsole = tostring(r[2])
      return orig(...)
    end
    return r[2], r[3]
  end
  return true
end

-- 每拍（约 600 ms）。inMenu = 有菜单压在局内上面（暂停/配装/结算），这时不重建。
function LabHud.tick(inMenu)
  LabHud.install()
  local want = LabHud.want()
  LabHud.on = want
  local C = rawget(_G, 'CONDITIONS')
  if type(C) ~= 'table' or type(C.InGame) ~= 'function' then
   if LabHud.note ~= 'no-conditions' then LabHud.note = 'no-conditions' LabHud.noteWant=nil LabHud.noteHm=nil LabHud.noteHid=nil LabHud.noteMenu=nil LabHud.noteCalm=nil rawset(_G, '__labHudNote', 'w=' .. tostring(want) .. ';no-conditions') end
   return
  end
  local ok, inGame = pcall(C.InGame)
  if not ok or not inGame then
   if LabHud.note ~= 'out' then LabHud.note = 'out' LabHud.noteWant=nil LabHud.noteHm=nil LabHud.noteHid=nil LabHud.noteMenu=nil LabHud.noteCalm=nil rawset(_G, '__labHudNote', 'w=' .. tostring(want) .. ';out') end
   LabHud.builtWant = nil LabHud.builtHm = nil LabHud.brKidsRoot = nil LabHud.brKids = nil LabHud.calm = 0 LabHud.consoleBuilt = nil return
  end
  local HM = rawget(_G, 'LUI').HudManager
  local okI, hm = pcall(HM.GetInstance)
  if not okI then return end
  hm = okI and hm or nil
  local h = hm and (hm.activeHud or hm.activeHUD)
  local hid = h and tostring(h.id) or ''
  -- 一次性现场证据：局内哪一步不满足（CONDITIONS / HudManager / 当前 HUD id / 重建计数）。
  -- 由泵带回日志，出包后 adb 直接读；逐字段比较，稳态不再每拍拼 note 字符串。
  local noteMenu = inMenu and true or false
  if LabHud.noteWant ~= want or LabHud.noteHm ~= (hm ~= nil) or LabHud.noteHid ~= hid
     or LabHud.noteMenu ~= noteMenu or LabHud.noteCalm ~= LabHud.calm then
   LabHud.noteWant, LabHud.noteHm, LabHud.noteHid = want, hm ~= nil, hid
   LabHud.noteMenu, LabHud.noteCalm = noteMenu, LabHud.calm
   local note = 'w=' .. tostring(want) .. ';g=1;hm=' .. tostring(hm ~= nil) .. ';id=' .. hid ..
    ';m=' .. tostring(noteMenu) .. ';c=' .. tostring(LabHud.calm)
   LabHud.note = note
   rawset(_G, '__labHudNote', note)
  end
  if want and hid == 'MobileVirtualGamepad' then
    -- 主机版要的就是 BR 排版；认出 BR 后不再重建（重建出来的还是同一个手游 BR HUD）。
    local br = LabHud.brLayout(h)
    if br and not LabHud.layoutDone then
      LabHud.layoutDone = true
      rawset(_G, '__labHudNote', 'BR console layout applied')
    end
    if br or LabHud.noConsole then LabHud.builtWant=want LabHud.builtHm=hm LabHud.consoleBuilt = true return end
  elseif want and hid ~= '' then
   LabHud.builtWant=want LabHud.builtHm=hm LabHud.consoleBuilt = true return          -- 已经是主机 HUD
  end
  -- 手游 HUD 是引擎默认：want=false 时绝不主动 CloseHud/CreateHud（旧版每局白重建一次，
  -- 而连杀奖励的平板/滚轮就挂在这套 HUD 上）。只有本局曾经切成主机版，才重建一次还原。
  if not want and not LabHud.consoleBuilt then LabHud.calm = 0 return end
  if inMenu then LabHud.calm = 0 return end
  LabHud.calm = LabHud.calm + 1
  if LabHud.calm < 5 then return end
  if not hm or (LabHud.builtWant == want and LabHud.builtHm == hm) then return end
  LabHud.builtWant=want LabHud.builtHm=hm
  local okR, err = pcall(hm.CloseHud,hm)
  if okR then okR, err = pcall(hm.CreateHud,hm) end
  if not okR then
    LabHud.fails = (LabHud.fails or 0) + 1
    LabHud.builtWant=nil LabHud.builtHm=nil
    -- 老外同样的收尾：失败 20 次就认账，不再每拍重试（重试本身会卡主线程）。
    if LabHud.fails > 20 then LabHud.builtWant=want LabHud.builtHm=hm end
    if LabHud.fails <= 3 then rawset(_G, '__labHudNote', 'hud rebuild failed: ' .. tostring(err)) end
  else
   LabHud.consoleBuilt = want and true or nil
  end
end

rawset(_G, '__labHudTick', LabHud.tick)
if not pcall(LabHud.install) then rawset(_G, '__labHudNote', 'hud install failed') end

-- gfx.lua:5515-5517 的门控 + 781-786 的取栈顶 + 5568 的调用点。
local function Lab_LobbyTick()
 -- 栈顶每拍只问一次引擎：泵后面的按钮绑定/PC hub 复用同一份（Lab.top，见 boot_core §7）。
 local ok,top=Lab.top()
 if not (ok and top and top.menu) then return end        -- 菜单栈为空：本拍什么都不做
 if top.name~='MainMenuMobile' then return end
 local menu=top.menu
 if rawget(_G,'__labLobbyMenu')~=menu then
  -- 换菜单 = 旧树已经被引擎销毁。**不要还原旧控件**：旧版在这里调 nfUnpinTag，
  -- 于是对已释放的元素执行 SetAlpha —— pcall 兜不住原生空指针，这就是「退局回大厅」的入口。
  -- 正确做法是直接丢弃旧引用：pin 表用弱键，随旧控件一起回收；新菜单会重新 hideHub 一次。
  if type(Lab.nf)=='table' then Lab.nf.pins=setmetatable({},{__mode='k'}) end
  rawset(_G,'__labLobbyMenu',menu)                       -- 每个菜单一次：缓存换人
 end
 if menu.__labHubDone then return end                    -- 这个菜单已经清过
 if not menu.MobileMainHubLayout then return end         -- 布局还没建好：下一拍再来，不打标记
 Lab.hideHub(top)
 menu.__labHubDone=true
end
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
    openCfg=openCfg, openRange=function() return type(pm.openTrainingRange)=='function' and pm.openTrainingRange(lab) or false end,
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
     if lab.side~=want or lab.sideRandom then
      lab.side=want
      lab.sideRandom=nil
      rawset(_G,'ProjectWZMHostTeam',want)
      if type(lab.rendererOptions)=='table' then lab.rendererOptions.team_side=want end
      lab.pendingSettings=true
     end
    end,
    section=function() return lab.section end,
    name=function() return Lab.cleanName(rawget(_G,'ProjectWZMLabPlayerName') or '') end,
   }
   -- 数据面 deps（lobby/lobbyRole/waiting/inMatch/menuBg/needSection/section + 两个占位子页）
   -- 由页面模块提供：泵的行数被 tests/python/test_pump_queue.py 钉着（<540 行），这里只合并。
   local extra=type(pm.pcHubDeps)=='function' and pm.pcHubDeps({lab=lab,lanRole=lanRoomRole,openPage=openPageTab}) or nil
   if type(extra)=='table' then for k,v in pairs(extra) do deps[k]=v end end
   if type(pm.buildOperators)=='function' then deps.openOperators=function() return pm.buildOperators(menu,deps) end end
   if type(pm.buildLoadouts)=='function' then deps.openGear=function() return pm.buildLoadouts(menu,deps) end end if type(pm.buildBarracks)=='function' then deps.openBarracks=function() return pm.buildBarracks(menu,deps) end end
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
  if l then pcall(l.setText,l,'选项') end; if type(pm)=='table' and type(pm.installRangeButton)=='function' then pcall(pm.installRangeButton,menu,lab,openPageTab) end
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
 xpcall(__labHookTick, labErr)
 -- __labPumpCount 照常累加；__labTick 正常由 boot_local 的 600ms heartbeat 驱动。
 -- 仅当上次完整泵以来 beat 未前进（heartbeat 没跑）时奇数拍补一次，beat 停走时下面另有兜底。
 local pc=(rawget(_G,'__labPumpCount') or 0)+1
 rawset(_G,'__labPumpCount',pc)
 local bn=rawget(_G,'__labBeatCount') or 0 local bl=rawget(_G,'__labLastPumpBeat')
 if pc%2==1 and (bl==nil or bn==bl) then local tk=rawget(_G,'__labTick') if type(tk)=='function' then pcall(tk) end end
 -- 一拍三件事：问一遍到期事项（开局状态机 / matchTick）→ 从待办队列带回一条字符串
 -- → 最后才重试没就绪的一次性安装。if 链已经收进 core 层，顺序与格式不变。
 -- 安装点放最后：它抛错仍然从 __labPump 以 ERR: 露出（不吞），但不会再把 tick/待办饿死 ——
 -- 之前一个 pending 安装点每拍报错，ProjectWZMMatchTick 就再也跑不到，开始按钮永远灰。
 local r=Lab.tick.due()
 if r then rawset(_G,'__labLastPumpBeat',bn) return r end
 local m=Lab.queue.drain()
 if m then rawset(_G,'__labLastPumpBeat',bn) return m end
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
