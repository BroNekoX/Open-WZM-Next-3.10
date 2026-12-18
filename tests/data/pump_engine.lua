-- tests/data/pump_engine.lua —— 假引擎（LUI / MenuBuilder / Dvar / MP_COMMON / 菜单树），
-- 用来把 boot_source() 拼出来的那个 chunk 真正跑起来，记录 __labPump 的返回字符串序列。
--
-- 为什么在 Lua 里：chunk 是 Lua 5.1 源码，node 里没有 Lua 运行时；项目已有的离线 Lua
-- 执行器是 tests/lua/test_contract.py 用的 lupa。JS 测试只负责驱动 + 断言 + 假 File 落盘。
--
-- 度量：pairs / table.concat 的调用次数（Lua 层分配的代表指标，见
-- docs/PERF-AUDIT-2026-12-13.md 的口径：这两者在引导体里每拍都会新建表/拼字符串）。
-- 只统计 chunk + 场景，不统计假引擎自身的构造。
--
-- 返回 {trace=…, pairs=…, concat=…, tickError=…, err=…}。

local G=_G

-- pairs / table.concat 的调用次数（分配代理指标）；只统计 chunk + 场景。
local counts={pairs=0,concat=0}
local real_pairs,real_concat=pairs,table.concat

-- ---------- 假控件树 ----------
-- 只实现引导体真的会调到的成员；缺的成员故意留空（引导体里的 pcall 会跳过）。
local Widget={}
Widget.__index=Widget
local function widget(id)
 return setmetatable({id=id,__kids={},__parent=nil},Widget)
end
function Widget:append(kid) kid.__parent=self local k=self.__kids k[#k+1]=kid return kid end
function Widget:addElement(kid) return self:append(kid) end
function Widget:getFirstChild() return self.__kids[1] end
function Widget:getNextSibling()
 local p=self.__parent
 if not p then return nil end
 for i=1,#p.__kids do if p.__kids[i]==self then return p.__kids[i+1] end end
 return nil
end
function Widget:getParent() return self.__parent end
function Widget:getRect() return 0,0,100,100 end
function Widget:setText(t) self.__text=tostring(t) end
function Widget:SetAlpha(a) self.__alpha=a end
function Widget:GetAlpha() return self.__alpha or 1 end
function Widget:SetButtonDisabled(v) self.__disabled=v and true or false end
function Widget:registerEventHandler(name,fn) self.__ev=self.__ev or {} self.__ev[name]=fn end
function Widget:SetFontSize() end
function Widget:SetAlignment() end
function Widget:SetScale() end
function Widget:SetAnchorsAndPosition() end
function Widget:SetHandleMouseTree() end
function Widget:SetHandleTouchTree() end
function Widget:SetHandleMouse() end
function Widget:SetFocusable() end
function Widget:RemoveFromParent() end
function Widget:Wait(ms) local w={ms=ms} self.__wait=w return w end

-- ---------- 引擎表 ----------
local function noop() end
local function key(tag,hash) return tag..'#'..hash end

-- 引导体用 debug.getupvalue + linedefined 校验原版菜单模块的内部链路
-- （boot_local 的「只跑原始本地模式 dvar 设置」块）。这里按同样的形状造一份：
-- linedefined 必须等于它校验的那个行号，上值链也必须对得上。
local function fakeFn(linedefined,nup)
 local names={}
 for i=1,nup do names[i]='u'..i end
 local src=string.rep('\n',linedefined-2)..'local '..table.concat(names,',')
   ..'\nreturn function() return '..table.concat(names,',')..' end'
 local outer=assert(load(src,'=fakefn','t'))
 return outer()
end

-- 场景里会改的“时间”：一律由场景推，不读真实时钟（否则轨迹不可复现）。
local now=1000

function G.pump_run(chunk_source)
 local trace={}
 -- 一次 pump 的 Lua 层分配次数（pairs + table.concat 调用数）：桥每 400~600 ms 调一次，
 -- 这是稳态成本的口径。max 是单拍峰值（改造前 if 链一次拼设置 JSON 就是峰值）。
 local pumpStats={total=0,max=0,n=0}
 local function rec(s) trace[#trace+1]=tostring(s) end
 local function pump()
  local before=counts.pairs+counts.concat
  local r=G.__labPump()
  local d=counts.pairs+counts.concat-before
  pumpStats.total=pumpStats.total+d
  pumpStats.n=pumpStats.n+1
  if d>pumpStats.max then pumpStats.max=d end
  rec(r)
  return r
 end

 -- ===== 假引擎 =====
 local Dvar={}
 Dvar[key('get','9e5be3b4bba4e0e')]=function(name,value) return 1 end
 Dvar[key('set','2414681ecab880f')]=function(name,value) return true end
 Dvar[key('setb','8ea06eedb58d872')]=function(name,value) return true end
 Dvar[key('map','e3cb005036e0c0f')]=function(name,value) return true end

 local Engine={}
 Engine[key('cpget','7b17d94988fd5d0')]=function(name) return 1 end
 Engine[key('cpset','9694388d6dac134')]=noop
 Engine[key('console','b81a5136c5503e4')]=function(cmd,arg) return true end
 Engine[key('stats','dabaa414ed6aabd')]=function(c) return 2 end
 Engine[key('mpassets','9258f49f515f97b')]=function() return true end
 Engine[key('upload','7c75e608ea39b5c5')]=function(cmd) return true end

 local Fences={}
 Fences[key('state','5d874d3bfe6fcb3')]=function(c,ref) return 3 end
 Fences[key('reset','205dedc43301538')]=function(c,src) return true end
 Fences[key('stats','882c95f1b7be433')]=noop
 Fences[key('read','6c6d08978b8c65')]=function(c,ref) return 3 end

 local Lobby={AllMembersPath='lobby.all',SquadMembersPath='lobby.squad',
  BotTeams={FFA=0,Friendly=1,Enemy=2},
  ClearMatchData=noop,LeavePublicLobby=noop}
 Lobby[key('botset','e91bda4a0c29fab')]=function(team,n) return true end
 Lobby[key('botskill','398f97ff7edb8b4')]=function(team,d) return true end
 Lobby[key('party','5f9b0f2b5d6708c')]=function(v) return true end

 local OPERATOR={GetAllOperatorsDataTable=function(c) return {} end,
  IsUnlocked=function(c,ref) return false end}
 local PLAYER_DATA={IO=function(c,g,m,s) return nil end,
  GetBRLeaguePlayStatsGroupIfActive=function(g) return g end}
 local LOADOUT={GetLoadoutStatsGroup=function() return 5 end,
  ValidatePlayerDataWeaponSetups=noop,ValidatePlayerDataWeaponSetupsForStatsGroup=noop}
 local CONDITIONS={InGame=function() return G.__fakeInGame==true end,
  IsMobileBreadcrumbsEnabled=function() return true end,
  IsDMZMatch=function() return false end,
  IsTouchEnabled=function() return false end}
 local LOOT={emptyID=0,
  itemTypes={OPERATOR=1,OPERATOR_SKIN=2,ATTACHMENT=3,CAMO=4,GUN_SCREEN=5,RETICLE=6,STICKER=7,CHARM=8},
  IsUnlocked=function() return false end,IsUnlockedWithID=function() return false end,
  IsItemEquippable=function() return false end,
  GetItemCategoryFromID=function(id) return 0 end,
  IsItemAvailableForCurrentProjectFromLootId=function(id) return false end,
  GetItemIDFromRef=function(ref) return 0 end}
 local PROGRESSION={IsUnlocked=function() return false end,IsUnlockedWithID=function() return false end,
  GetWeaponLevel=function() return 0 end,GetWeaponDisplayLevel=function() return 0 end,
  GetWeaponCurrentLevelXP=function() return 0 end,GetMaxWeaponLevel=function() return 0 end,
  GetMaxWeaponDisplayLevel=function() return 0 end,GetWeaponMaxLevelXP=function() return 0 end,
  GetWeaponLevelMinXP=function() return 0 end,GetWeaponProgress=function() return nil end}
 local WEAPON={IsCamoUnlocked=function() return false end,
  GetCamoDataForWeaponAndRef=function() return nil end,GetCamoDataForRef=function() return nil end,
  GetMasterChallengeCompletionCount=function() return 0 end}
 local ATTACHMENT={IsUnlocked=function() return false end}
 local GUNSMITH={AreAnyModSlotsUnlocked=function() return false end,
  CountModSlotsUnlocked=function() return 0 end,GetCategoryLockDetails=function() return {} end}
 local CHALLENGE={IsChallengeComplete=function() return false end}
 local CSV={operators={file='op.csv'},operatorSkins={file='skin.csv'},
  ReadRow=function(t,i) return nil end}
 local STRINGTABLE={}
 STRINGTABLE[key('rows','fd4e49a34dd43ae')]=function(file) return 0 end
 local PLAYERDATA={}
 PLAYERDATA[key('io','8b73907b55c4d71')]=function(c,g,m,s) return nil end
 local CLIENTCHARACTER={InvalidatePlayerCustomizationVersion=noop,
  GetLocalPlayerCharacterIndex=function() return nil end}
 local MLG={SetUsingMLGRules=noop}
 local MatchRules={}
 MatchRules[key('mode','e859fda0484d3de')]=function(mode) return true end
 MatchRules[key('enable','4ab57db91146f919')]=function(v) return true end
 MatchRules[key('set','9550565068844cb')]=function(scope,k,v) return true end
 MatchRules[key('get','3a9f1f51625857f')]=function(scope,k) return 0 end
 local SOCIAL={}
 SOCIAL[key('postload','4cffbe37f5e69bb')]=noop

 local menu=widget('MainMenuMobile')
 local trigger=menu:append(widget('MobileGameModeSelected'))
 trigger:append(widget('Title'))
 trigger:append(widget('Subtitle'))
 -- 设置按钮必须排在另一个子节点之后：findById 要真的走兄弟链才找得到它。
 -- （只取第一个子节点的 walk 会让绑定静默失效：按钮文字不变、点了没反应。）
 local store=menu:append(widget('StoreButton'))
 store:append(widget('Label'))
 store:append(widget('Icon'))
 G.__labTestStore=store
 local play=widget('MobilePlayButton')
 menu.MobileMainHubLayout={MobilePlayPanel={MobilePlayButton=play}}
 local top={name='MainMenuMobile',menu=menu,onTop=true,opening=false}
 local flow={menuInfoStack={}}

 G.LUI={primaryRoot={Wait=function() return {} end,getRect=function() return 0,0,1920,1080 end},
  FlowManager={GetFlowManager=function() return flow end,GetStackTop=function() return top end,
   RequestAddMenu=function() return true end,RequestLeaveMenu=noop,
   RequestLeaveMenuByName=noop,PopMenuStackUpToMenu=noop},
  FenceGroup={STATE={pass=true}},Fence={FenceObjectState={PASSING=3}},
  Alignment={Left=1,Center=2},HudManager=nil,
  DataSourceInGlobalModel={new=function(path) return {SetValue=noop} end}}
 -- MenuBuilder 的构造器表在引导体里靠 debug.getupvalue 反射（boot_equip 的
 -- mainmenumobile / mobilecustomizationhub 两个安装块）。形状（上值位置 + linedefined）
 -- 必须与引导体校验的一致，否则它按设计直接 error。
 local menuConstructors={}
 do
  local post=fakeFn(345,2)
  local ctor=fakeFn(685,2) debug.setupvalue(ctor,2,post)
  menuConstructors.mainmenumobile=ctor
  local playerCard=fakeFn(175,1)
  local gearPost=fakeFn(349,4) debug.setupvalue(gearPost,4,playerCard)
  local gearCtor=fakeFn(720,1) debug.setupvalue(gearCtor,1,gearPost)
  menuConstructors.mobilecustomizationhub=gearCtor
 end
 local buildRegistered=fakeFn(1,1) debug.setupvalue(buildRegistered,1,menuConstructors)
 G.MenuBuilder={BuildRegisteredType=buildRegistered,
  LoadFile=noop,IsTypeRegistered=function(name) return false end,registerType=noop}
 G.FenceGroups={}
 G.FrontEndScene={SetGameModeLobbyScene=noop}
 G.DataSources={frontEnd={lobby={isMatchMaking=nil},
   frontend3D={isSceneRenderable={GetValue=function(self,c) return true end}}},
  inGame={HUD={isCDNRunning={GetValue=function() return false end}}}}
 G.InitLobbyDataSources=noop
 G.CoD={StatsSource={OFFLINE=2,ONLINE=1},
  StatsGroup={PrivateLoadouts=1,WZPrivateLoadouts=2,RankedLoadouts=3,WZRankedLoadouts=4,
   NonGame=5,Ranked=6},
  GetMPSystemLinkCfg=function() return 'systemlink-cfg' end}
 G.Dvar=Dvar
 G.Engine=Engine
 G.Fences=Fences
 G.Lobby=Lobby
 G.OPERATOR=OPERATOR
 G.PLAYER_DATA=PLAYER_DATA
 G.LOADOUT=LOADOUT
 G.CONDITIONS=CONDITIONS
 G.LOOT=LOOT
 G.PROGRESSION=PROGRESSION
 G.WEAPON=WEAPON
 G.ATTACHMENT=ATTACHMENT
 G.GUNSMITH=GUNSMITH
 G.Challenge=CHALLENGE
 G.CSV=CSV
 G.StringTable=STRINGTABLE
 G.PlayerData=PLAYERDATA
 G.CLIENTCHARACTER=CLIENTCHARACTER
 G.MLG=MLG
 G.MatchRules=MatchRules
 G.Social=SOCIAL
 G.CDNI={}
 G.MP_COMMON={StartPrivateMatch=function() G.__fakeInGame=true return true end,
  StopGameLobbyAndWakePrivateParty=noop}
 G.Streaming={}
 G.Streaming[key('load','6e493c1b436663f6')]=function(v) return true end
 G.DownloadManager={}
 G.DownloadManager[key('init','a8afce13fe619f24')]=function() return true end
 G.Prefetch={}
 G.Prefetch[key('hub','9b55c27cd76b4eea')]=function(name) return true end
 G.CDNI={}
 G.CDNI[key('packs','54a1c71f3a918166')]=function() return {} end
 G.CDNI[key('down','d405c27a630cef14')]=function(i,prio) return true end
 G.CDNI[key('init','6dd5cbe52b548a7e')]=function() return true end
 -- 原版菜单模块（引导体按 upvalue 链安装它的本地模式 dvar 设置；形状必须对得上）。
 do
  local reset=fakeFn(86,1)
  local enterLocal=fakeFn(70,3) debug.setupvalue(enterLocal,1,reset)
  local localPlay=fakeFn(60,3) debug.setupvalue(localPlay,3,enterLocal)
  local post=fakeFn(50,2) debug.setupvalue(post,2,localPlay)
  local offline=fakeFn(40,1) debug.setupvalue(offline,1,post)
  G.package.loaded['ui.generated.menus.mainmenuoffline']={MainMenuOffline=offline}
 end
 G.MainMenuMobileUtils={Set3DScene=noop,DisplayMainOperators=noop}
 G.ProjectWZMSavedEquipment={}
 G._1080p=1
 G.FONTS={PrimaryBold={File='bold'},GetFont=function(f) return f end}
 G.loadstring=function(s) return load(s,'=page','t') end
 G.os.time=function(t) if t then return os.date('*t',t) end return now end

 -- 引导体用到的两个诊断全局：测试结束时检查有没有悄悄出错。
 G.__labLastErr=nil
 G.__labTickError=nil

 -- ===== 计数开始（从这里起只统计 chunk + 场景） =====
 G.pairs=function(t) counts.pairs=counts.pairs+1 return real_pairs(t) end
 G.table.concat=function(t,sep,i,j) counts.concat=counts.concat+1 return real_concat(t,sep,i,j) end

 local function boot()
  local f=assert(load(chunk_source,'=boot','t'))
  return f()
 end

 -- 引导期的“重推”：UI 库还没齐 / 菜单栈还没到 MainMenuMobile 时，桥每拍重调一次
 -- 引导体（老代码因此把安装块整个重跑一遍；core 层的目的就是让这一步只做一次）。
 -- A: 连 MenuBuilder 都没有
 local savedBuilder=G.MenuBuilder
 G.MenuBuilder=nil
 rec('boot-a:'..tostring(boot()))
 G.MenuBuilder=savedBuilder
 -- B/C: UI 库齐了，但栈顶还不是 MainMenuMobile
 top.name='SplashMenu'
 rec('boot-b:'..tostring(boot()))
 rec('boot-c:'..tostring(boot()))
 top.name='MainMenuMobile'
 local function step(n) for _=1,n or 1 do pump() end end

 -- ===== 场景：大厅 → 点开始 → 开局 → 回大厅 =====
 rec('boot:'..tostring(boot()))
 step(3)
 local lab=G.ProjectWZMLocalCustomization
 -- 大厅里改设置（页面只置标记，泵统一带回桥）
 lab.pendingName='测试手'
 step(1)
 lab.pendingGyro=true
 step(1)
 lab.pendingSensorHz=240
 step(1)
 lab.pendingRenderPct=75
 step(1)
 lab.exportLogs=true
 step(1)
 lab.pendingTextureQuality=1
 step(1)
 G.ProjectWZMVerdanskLog='ready'
 step(1)
 lab.pendingOldMap='mp_mgl_catedral'
 step(1)
 lab.pendingSettings=true
 step(1)
 -- 点开始
 play.__ev.button_action()
 step(8)
 -- 等 startPending 的 1 秒门槛过去（假时钟由场景推）
 now=now+3
 step(4)
 -- 引擎那边点火：菜单 Wait(1500) 的回调 = StartPrivateMatch
 if menu.__wait and menu.__wait.onComplete then menu.__wait.onComplete() end
 G.__fakeInGame=true
 step(3)
 -- 配装落盘：模拟界面写了一个叶子（store.drain 的输入）
 local store=lab.persistence
 if store then
  if store.order then
   store.order[#store.order+1]='fallback'
   store.pending['fallback']='{"group":0,"mode":null,"path":["operator"],"value":"1"}'
   store.queued['fallback']=true
  else
   store.pending[#store.pending+1]='{"group":0,"mode":null,"path":["operator"],"value":"1"}'
  end
 end
 step(2)
 -- 回大厅
 G.__fakeInGame=false
 step(4)
 -- 同一 VM 重推（引导体重跑一次；老代码的安装块会跟着重跑）
 rec('boot2:'..tostring(boot()))
 step(3)
 -- 再推一次：__labBoot310 已置位，gate 直接调泵
 rec('boot3:'..tostring(boot()))
 step(1)

 local storeG=G.__labTestStore
 local storeLbl=storeG and storeG:getFirstChild()
 return {trace=trace,pairs=counts.pairs,concat=counts.concat,
  pumpTotal=pumpStats.total,pumpMax=pumpStats.max,pumps=pumpStats.n,
  tickError=G.__labTickError and tostring(G.__labTickError) or '',
  lastErr=G.__labLastErr and tostring(G.__labLastErr) or '',
  inGame=G.CONDITIONS.InGame() and 'true' or 'false',
  storeLabel=storeLbl and storeLbl.__text or '',
  storeBound=(storeG and storeG.__ev and storeG.__ev.button_action) and true or false}
end

