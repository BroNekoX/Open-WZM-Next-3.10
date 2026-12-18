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
local function lanRoomRoster()
 local n,seatHost=0,nil
 pcall(function()
  local c=tonumber(Lobby.GetCurrentNumLobbyMembers(0)) or 0
  local ds=LUI.DataSourceInGlobalModel
  for i=0,math.min(c,18)-1 do
   local x=0
   pcall(function() x=tonumber(ds.new('alwaysLoaded.activeParty.members.'..i..'.xuid'):GetValue(0)) or 0 end)
   if x>4294967296 then
    n=n+1
    if seatHost==nil then
     local idx=nil
     pcall(function() idx=tonumber(ds.new('alwaysLoaded.activeParty.members.'..i..'.memberIndex'):GetValue(0)) end)
     if idx==0 then
      local mine=nil
      pcall(function() mine=ds.new('alwaysLoaded.activeParty.members.'..i..'.isMyPlayer'):GetValue(0) end)
      if mine==true or mine==1 then seatHost=true
      elseif mine==false or mine==0 then seatHost=false end
     end
    end
   end
  end
 end)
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
local function lanRoomRole()
 local n,seatHost=lanRoomRoster()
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
