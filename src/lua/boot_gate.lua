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
-- LAB_UI_TARGET_BEGIN
local function labUiTarget(checkMenu,matchHint)
 local C=rawget(_G,'CONDITIONS')
 local inMatch=matchHint or rawget(_G,'__labInMatch')==1
 if type(C)=='table' and type(C.InGame)=='function' then
  local ok,v=pcall(C.InGame)
  if ok then inMatch=v end
 end
 if rawget(_G,'FrontEndScene')==nil and inMatch then return 'match' end
  local B=rawget(_G,'MenuBuilder') local O=rawget(_G,'OPERATOR')
  local P=rawget(_G,'PLAYER_DATA') local L=rawget(_G,'LUI')
  local missing
  if type(B)~='table' or type(B.BuildRegisteredType)~='function' then missing='MenuBuilder.BuildRegisteredType' end
  if not missing and (type(O)~='table' or type(O.GetAllOperatorsDataTable)~='function') then missing='OPERATOR.GetAllOperatorsDataTable' end
  if not missing and (type(P)~='table' or P.IO==nil) then missing='PLAYER_DATA.IO' end
  if not missing and rawget(_G,'FrontEndScene')==nil then missing='FrontEndScene' end
  if not missing and (type(L)~='table' or L.primaryRoot==nil) then missing='LUI.primaryRoot' end
 if missing then return 'waiting-ui-libraries:'..missing end
 if checkMenu then
  local lab=rawget(_G,'ProjectWZMLocalCustomization')
  if not lab or not lab.autoReady then
   local fm=L.FlowManager
   if not fm or not fm.GetFlowManager or not fm.GetStackTop then return 'waiting-ui-libraries:FlowManager' end
   local flow=fm.GetFlowManager(L.primaryRoot)
   local top=flow and fm.GetStackTop(flow)
   if not top or top.name~='MainMenuMobile' then return 'waiting-mobile-boot' end
  end
 end
 return 'lobby'
end
-- LAB_UI_TARGET_END
do
 local target=labUiTarget()
 if target~='match' and target~='lobby' then return target end
 local inMatch=target=='match'
-- static: Recomp 202701010023 defaultLua:1-32. A regular shop uses 1, not the
-- shared sale bit 2. Only the mobile price mask changes, never the shared table.
local function brShopTick()
 local K=rawget(_G,'BR_MOBILE_ARMORY_KIOSK')
 if type(K)~='table' then return end
 local A=rawget(_G,'BR_ARMORY_KIOSK')
 local V=type(A)=='table' and rawget(K,'OPEN_MENU_VALUE')
 if type(V)=='table' and V==rawget(A,'OPEN_MENU_VALUE') and V.FIRE_SALE==2 and V.REGULAR==1 then
  local c={} for k,v in pairs(V) do c[k]=v end
  c.FIRE_SALE=6 K.OPEN_MENU_VALUE=c
 end
 if type(K.GetKioskItemsListOrdered)=='function' and not rawget(K,'wzmShopWrapped') then
  local orig=K.GetKioskItemsListOrdered
  K.GetKioskItemsListOrdered=function(c,opts,...)
   local r=orig(c,opts,...)
   if type(opts)=='table' and not opts.includeAllTabs and type(r)=='table' and #r==0 then
    local original=opts.includeAllTabs
    opts.includeAllTabs=true
    local ok,all=pcall(orig,c,opts,...)
    opts.includeAllTabs=original
    if ok and type(all)=='table' then return all end
   end
   return r
  end
  K.wzmShopWrapped=true
 end
end
Lab.brShopTick=brShopTick
-- Both the lobby and a newly created match VM use this implementation. The latter
-- stops at MATCH_END: neither the lobby widget helpers nor its pump exist there.
if type(rawget(_G,'__labHudTick'))~='function' then
local LabHud = { seen = setmetatable({}, {__mode='k'}) }
local function wantConsole()
  local v=rawget(_G,'ProjectWZMHudConsole')
  if v~=nil then return tonumber(v)==1 end
  local s=rawget(_G,'ProjectWZMSavedSettings')
  return type(s)=='table' and type(s.gfx)=='table' and tonumber(s.gfx.i_hud_style)==1
end

-- static: Recomp 202701010023 gfx:6115. Loadout, death and gunless streaks have no currentWeapon.
local function playerReady()
  local d=rawget(_G,'DataSources')
  local p=d and d.inGame and d.inGame.player
  local w=p and p.weapons and (p.weapons[1] or p.weapons['1'])
  if not (w and w.baseWeapon and p.health) then return false end
  local gun=w.baseWeapon:GetValue(0)
  return (tonumber(p.health:GetValue(0)) or 0)>0 and type(gun)=='string' and gun~='' and not gun:find('gunless',1,true)
end

LabHud.layout = {
  { 'BRMinimapWrapper', 18, 14, 0.75 }, { 'BRMatchStatusInfoWrapper', 330, 18, 0.8 },
  { 'MissionTrackerWrapper', 330, 58, 0.8 }, { 'TeamHealthBarContainerWrapper', 14, 330, 0.8 },
  { 'ObituaryWrapper', 14, 610, 0.8 }, { 'ArmorHealthWrapper', 18, 1046, 0.7 },
  { 'CompassWrapper', nil, nil, 0.8 }, { 'EquipmentAreaWrapper', nil, nil, 0.85 },
  { 'AmmoCounterWrapper', nil, nil, 0.85 },
}
LabHud.hide = { 'MicrophoneButtonWrapper', 'PauseButtonWrapper' }

local function brFind(e, id, d)
  if d > 3 or not e or not e.getFirstChild then return nil end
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
  if not PR then return true end
  local ok, _, _, RW, RH = pcall(PR.getRect, PR)
  if not ok or not RH or RH <= 0 then return true end
  local k = RH / 1080
  local vw = RW / k
  for _, p in ipairs(LabHud.layout) do
    local e = kids[p[1]]
    if e then
      local sc = p[4] or 1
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
    if e and e.SetAlpha and (not e.GetAlpha or e:GetAlpha() ~= 0) then e:SetAlpha(0) end
  end
  return true
end

-- static: Recomp 202701010023 gfx:6065-6077. Release the detached tree before the next HUD allocation.
function LabHud.release()
  LabHud.brKidsRoot, LabHud.brKids = nil, nil
  collectgarbage('collect')
end

local function noTouch() return false end
local function install(HM)
  if not rawget(HM, '_labClose') and type(HM.CloseHud) == 'function' then
    local close = HM.CloseHud
    rawset(HM, '_labClose', close)
    HM.CloseHud = function(self, ...)
      local had = self and (self.hud or self.activeHud or self.activeHUD) ~= nil
      close(self, ...)
      if had then LabHud.release() end
    end
  end
  if rawget(HM, '_labCreate') then return true end
  local orig=HM.CreateHud
  rawset(HM,'_labCreate',orig)
  HM.CreateHud=function(self,...)
    local C=rawget(_G,'CONDITIONS')
    if not wantConsole() or not C or not C.IsTouchEnabled or not C.InGame or not C.InGame() then
      return orig(self,...)
    end
    local touch=C.IsTouchEnabled
    C.IsTouchEnabled=noTouch
    local ok,a,b=pcall(orig,self,...)
    C.IsTouchEnabled=touch
    if ok then return a,b end
    -- BR has no native console HUD. Keep its touch tree for the BR layout; a missing
    -- currentWeapon instead belongs to a temporary spawn/killstreak transition.
    local err=tostring(a)
    rawset(_G,'__labHudNote','create:'..err:sub(1,140))
    local x,y=orig(self,...)
    local h=self and (self.activeHud or self.activeHUD)
    if h and not err:find('currentWeapon',1,true) then LabHud.seen[h]=true end
    return x,y
  end
end

function LabHud.tick(inMenu)
  local C=rawget(_G,'CONDITIONS')
  if not C or not C.InGame then return end
  if not C.InGame() then
    if not LabHud.out then
      LabHud.out=true
      LabHud.brKidsRoot, LabHud.brKids = nil, nil
      rawset(_G,'__labHudNote','w='..tostring(wantConsole())..';out')
    end
    return
  end
  local L=rawget(_G,'LUI')
  local HM=L and L.HudManager
  if type(HM)~='table' or type(HM.CreateHud)~='function' then return end
  install(HM)
  if not wantConsole() or not HM.GetInstance or not HM.CloseHud then return end
  local hm=HM.GetInstance()
  local h=hm and (hm.activeHud or hm.activeHUD)
  if not h or h.id~='MobileVirtualGamepad' then return end
  if LabHud.brLayout(h) or LabHud.seen[h] then return end
  if inMenu==nil then
    Lab.frame()
    local ok,top=Lab.top()
    if not ok then return end
    inMenu=top and top.name
  end
  if inMenu or not playerReady() then return end
  -- Deduplicate by actual widget, not VM or manager: streaks replace only the widget.
  LabHud.seen[h]=true
  h=nil
  hm:CloseHud()
  hm:CreateHud()
  local replacement=hm.activeHud or hm.activeHUD
  if replacement then LabHud.seen[replacement]=true end
end
rawset(_G,'__labHudTick',LabHud.tick)
end
if inMatch and rawget(_G,'FrontEndScene')==nil then
  local hudTick=rawget(_G,'__labHudTick')
  local saved=rawget(_G,'ProjectWZMSavedSettings')
  local keyboard=type(saved)=='table' and type(saved.gfx)=='table' and tonumber(saved.gfx.keyboard_mouse)==1
  local lastMenu
  if type(rawget(_G,'__labPump'))~='function' then
   rawset(_G,'__labPump',function()
    local loading=rawget(_G,'__labLoadingTick')
    if loading and loading(false) then rawset(_G,'__labLoadingTick',nil) end
    if type(Lab.lobbyKeepTick)=='function' then pcall(Lab.lobbyKeepTick) end
    -- Named menus take input away from the synthetic pad. The gameplay HUD has no stack name.
    local open
    if keyboard then
     Lab.frame()
     local ok,top=Lab.top()
     if ok then open=not not (top and top.name) end
    end
    brShopTick()
    local ok,err=pcall(hudTick,open)
    if not ok then rawset(_G,'__labHudNote',tostring(err):sub(1,140)) end
    if open~=nil and open~=lastMenu then lastMenu=open return open and 'kbm-menu:1' or 'kbm-menu:0' end
    local n=rawget(_G,'__labHudNote')
    if n~=nil then rawset(_G,'__labHudNote',nil) return 'hud:'..tostring(n) end
    return nil
   end)
  end
  rawset(_G,'__labInMatchBoot',(rawget(_G,'__labInMatchBoot') or 0)+1)
  return 'boot-ok:in-match'
end
end
-- LAB_UI_MATCH_END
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
local function lanJoinPending()
 local st=rawget(_G,'ProjectWZMLanState')
 if st and st.joinBusy then return true end
 local lab=rawget(_G,'ProjectWZMLocalCustomization')
 return lab and lab.lanRoomJoinAt and (not st or st.joinAck~=lab.lanJoinSeq) and os.time()-lab.lanRoomJoinAt<30
end
local function lanRoomHostFlag()
 local ph=rawget(_G,'ProjectWZMLanHosting')
 if ph==true then return true end
 if ph==false then return false end
 local st=rawget(_G,'ProjectWZMLanState')
 if type(st)=='table' and (st.hosting==true or st.hosting==1) then return true end
 -- A local private party also has a host. Only the LAN bridge or a multiplayer roster
 -- establishes a network room, including during the first tick of a new UI VM.
 return false
end
local function lanRoomRole(fresh)
 local n,seatHost
 if fresh then n,seatHost=lanRoomRosterNow() else n,seatHost=lanRoomRoster() end
 local host
 if n>1 and seatHost~=nil then host=seatHost else host=lanRoomHostFlag() end
 if host then return 'host',n end
 if n>1 then return 'guest',n end
 -- 局内新 VM 常没有前台 roster；桥保存的 guest 身份只在原生 party 结束或主动退出后清除。
 local ls=rawget(_G,'ProjectWZMLanState')
 if type(ls)=='table' and tonumber(ls.lanRevision) and tonumber(ls.lanGuest)==1 then return 'guest',n end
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
 -- 本地意图只覆盖命令尚未消费的窗口；回执后完全由桥驱动。
 local pending=lanJoinPending()
 if not pending or roleName~='solo' then lab.lanRoomJoinAt=nil end
 if not pending and roleName~='guest' then lab.lanExitPending=nil end
 -- 房主必须能使用普通主菜单选择模式和地图。
 local eligible=(roleName=='guest') or (roleName=='solo' and pending)
 local ms=rawget(_G,'ProjectWZMMatchStart')
 local idle=(type(ms)=='table' and ms.phase=='idle')
 local ov=menu.__labRoomUI
 if ov then
  if idle and eligible then
   local rf=ov.__labRoomRefresh
   if type(rf)=='function' then pcall(rf) end
  else
   menu.__labRoomUI=nil
   if nm=='labmodeselect' then menu.__labRoomHiddenUI=ov lanRoomShow(ov,false)
   else pcall(function() ov:RemoveFromParent() end) end
   if idle then lab.lanRoomDismissed=false end
  end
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
 -- 触摸树在菜单 build 时定型；复用预建层，事后 addElement 的按钮收不到事件。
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
-- 回大厅等引擎重建前端时，桥会每 300~600 ms 重调一次引导体；初始化早已完成，只差
-- ensureLobby 下一次返回 map-choice-ready。走下面的短路径，不重跑整段引导（实测每次 60~110 ms）。
do
 local probe=rawget(_G,'__labLobbyProbe')
 if type(probe)=='function' then
  local r=probe()
  if r~=nil then return r end
 end
end
