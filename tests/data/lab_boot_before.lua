-- 只有「引导已完成 且 泵真的还在」才短路。旧版只看 __labBoot310：回大厅时引擎新建 UI VM，
-- persistence 把 __labBoot310 恢复回来、但函数不会恢复（泵是 nil），于是这里 return nil()
-- → "attempt to call a nil value" → 桥判成 VM 重建 → 进程 SIGABRT。这是回大厅闪退的真因。
local __p=rawget(_G,'__labPump')
if rawget(_G,'__labBoot310') and type(__p)=='function' then return __p() end
-- 前向声明：Lab 表在文件后半段（大厅骨架）才初始化，但 __labApplyGfx 闭包要用 Lab.pageModule()。
-- 必须放在 chunk 顶层：放到 __labApplyGfx 前面时它落在某个 do 块里，2003 行的 Lab={} 仍然
-- 被 LUI 环境当成「创建全局变量」而抛错（2026-12-14 设备：ui:gfx:...:2188 LUI Error）。
local Lab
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
do local unused=(function()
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

end)() end

-- Self-driving heartbeat, armed at the top of the chunk so the early returns
-- below cannot skip it. Pushing a chunk into the UI state every 1.5 s is what
-- corrupted the engine (crash at libgame+0x4a880b8), so after the first push
-- the menu drives itself from the UI root timer.
do
 if not rawget(_G,"__labBeatOn") then
  local function arm()
   local r=rawget(_G,"LUI")
   r=r and r.primaryRoot
   if r==nil then return false end
   return pcall(function() r:Wait(600).onComplete=function() local b=rawget(_G,"__labBeat") if type(b)=="function" then b() end end end)
  end
  local beat
  beat=function()
   rawset(_G,"__labBeatCount",(rawget(_G,"__labBeatCount") or 0)+1)
   pcall(function()
    local f=rawget(_G,"__labTick")
    if type(f)=="function" then f() end
   end)
   if not arm() then
    pcall(function()
     local fm=LUI.FlowManager
     local flow=fm.GetFlowManager(LUI.primaryRoot)
     local top=fm.GetStackTop(flow)
     local m=top and top.menu
     if m then m:Wait(600).onComplete=beat end
    end)
   end
  end
  rawset(_G,"__labBeat",beat)
  if arm() then rawset(_G,"__labBeatOn",true) end
 end
end
local function native(t,h) for k,v in pairs(t) do if tostring(k):find(h,1,true) then return v end end error("Missing native "..h) end
local lab=rawget(_G,"ProjectWZMLocalCustomization")
if not lab or not lab.autoReady then
 local flow=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
 local initialTop=LUI.FlowManager.GetStackTop(flow)
 if not initialTop or initialTop.name~="MainMenuMobile" then return "waiting-mobile-boot" end
 if not rawget(_G,"ProjectWZMSetLocalMode") then
do local unused=(function()
-- Run only the original local-play dvar setup, without navigating menus.
MenuBuilder.LoadFile("mainmenuoffline")
local module=package.loaded["ui.generated.menus.mainmenuoffline"]
if type(module)~="table" then error("Original offline menu module unavailable") end
local _,post=debug.getupvalue(module.MainMenuOffline,1)
local _,localPlay=debug.getupvalue(post,2)
local _,enterLocal=debug.getupvalue(localPlay,3)
local _,reset=debug.getupvalue(enterLocal,1)
if debug.getinfo(reset,"S").linedefined~=86 then error("Wrong original reset function") end
if not rawget(_G,"ProjectWZMDvarWrites") then
 rawset(_G,"ProjectWZMDvarWrites",{})
 for key,fn in pairs(Dvar) do
  if tostring(key):find("8ea06eedb58d872",1,true) then
   Dvar[key]=function(name,value,...)
    local writes=ProjectWZMDvarWrites
    if #writes<50 then writes[#writes+1]=tostring(name).."="..tostring(value).." "..debug.traceback() end
    return fn(name,value,...)
   end
   break
  end
 end
end
reset()
rawset(_G,"ProjectWZMSetLocalMode",reset)
return "Original offline dvar setup applied without navigation"

end)() end

 end
 -- A delayed stock party/config callback can change the stats source after
 -- initial mode setup. Reassert it only during local lobby initialization.
 if native(Engine,"dabaa414ed6aabd")(0)~=CoD.StatsSource.OFFLINE then
  ProjectWZMSetLocalMode()
 end
 if not native(Engine,"9258f49f515f97b")() then
do local unused=(function()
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

end)() end

  return "waiting-mp-assets"
 end
 native(Fences,"5d874d3bfe6fcb3")(0,"PLAYERSTATS_OFFLINE")
do local unused=(function()
-- Initialize only the isolated lab's offline stats using its own reset path.
local function native(t,hash)
 for k,v in pairs(t) do if tostring(k):find(hash,1,true) then return v end end
 error("Missing native function "..hash)
end
if native(Engine,"dabaa414ed6aabd")(0)~=CoD.StatsSource.OFFLINE then error("Offline source required") end
if not native(Fences,"205dedc43301538")(0,CoD.StatsSource.OFFLINE) then return "No local reset requested" end
native(Fences,"882c95f1b7be433")(0,CoD.StatsSource.OFFLINE)
local state=native(Fences,"5d874d3bfe6fcb3")(0,"PLAYERSTATS_OFFLINE")
return "Original offline stats reset invoked; fence state="..tostring(state)

end)() end

 if native(Fences,"6c6d08978b8c65")(0,"PLAYERSTATS_OFFLINE")~=LUI.Fence.FenceObjectState.PASSING then return "waiting-local-stats" end
do local unused=(function()
-- Diagnostic catalog access for the separate lab's OFFLINE profile only.
-- Catalog presence is not proof that every model/dependency is installed.
local function native(t,h)
 for k,v in pairs(t) do if tostring(k):find(h,1,true) then return v end end
 error("Missing "..h)
end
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

end)() end
do local unused=(function()
local lab=rawget(_G,"ProjectWZMLocalCustomization")
if not lab then error("Local customization setup required") end
local original=lab.originals.playerDataIO
local getIO
for k,v in pairs(PlayerData) do if tostring(k):find("8b73907b55c4d71",1,true) then getIO=v end end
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

end)() end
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
do local unused=(function()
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
end)() end
do local unused=(function()
local lab=ProjectWZMLocalCustomization
if lab.persistence then return end
-- 打开本地对局/高级选项页再返回时，引擎会新建一个 UI VM：_G 全新，persistence 不在，
-- 整块重跑，restoreAll 又把 JSON 写回引擎一遍 —— 这就是「第二套背包」的来源。
-- 但整块跳过也是错的：新 VM 里连采集钩子和 drain 都没有，玩家之后改的配装不入队、
-- 不写档，重启就回滚。所以现在只跳过 restoreAll（写回引擎），其余照装。
local alreadyApplied=rawget(_G,'ProjectWZMEquipApplied')==true
-- 配装持久化 v3：路径去重 + 树形重放 + 值类型保真
--   v1 把每次 set 变成一条 op 追加进 pending，同一格改十次就攒十条，
--   桥上的 JSON 字符串、JS 侧数组、写盘文件一起线性变长 —— 越玩越慢。
--   v2 改成树，但存的是 set() 的**参数**：界面把数字传成字符串（skin "1072"）
--   时，存档里就永远是字符串，回放写回去引擎不认，读回永远对不上。
--   v3 存引擎 get() 回来的规范值，回放前再按引擎当前类型对齐一次。
--   v3.1 修：标量父节点被扩展时保留 $v（父值不再被“先写父后写子”丢掉）、
--        本会话第一次写某 group/mode 时补建行（reapply 才看得到新组/新模式）、
--        root meta 按 group/mode 缓存（PLAYER_DATA.IO 不再每次新建 meta）。
local store={nodes=setmetatable({},{__mode="k"}),pending={},order={},queued={},seen={},live={},
             metas={},restoring=false,restored=0,failed=0,mismatch=0,written=0,
             skipped=0,deferred=0,roots={},rows={}}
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
local function pathKey(group,mode,path)
 local t={tostring(group),tostring(mode)}
 for i=1,#path do t[#t+1]=type(path[i])=="number" and ("#"..path[i]) or path[i] end
 return table.concat(t,"\1")
end
-- 类型不能互换：引擎里字符串 id 和数字索引是两套命名空间。实测同一个
-- 特遣队员皮肤，写 "1072"（商城 id）显示的是玩家选的那套，写 363（索引）
-- 会换成另一套外观。所以这里一个字节都不猜，存档是什么类型就写什么类型。
-- 这三个一定要在 track 之前声明：__index 里的 set 包装是闭包，
-- 声明在它后面就会解析成全局 nil，读回校验永远走 fallback。
local function eqIndex(o,k) return o[k] end
local function eqGet(o) return o:get() end
local function eqSet(o,v) return o:set(v) end
-- 入队一次落盘。同一路径只保留最后一条，槽位顺序由 order 记录。
local function queueLeaf(group,mode,path,value)
 local enc=scalar(value)
 if not enc then return end
 local parts={}
 for i=1,#path do local s=scalar(path[i]) if not s then return end parts[i]=s end
 if #parts==0 then return end
 local id=pathKey(group,mode,path)
 store.pending[id]='{"group":'..group..',"mode":'..(scalar(mode) or 'null')
   ..',"path":['..table.concat(parts,',')..'],"value":'..enc..'}'
 if not store.queued[id] then store.queued[id]=true store.order[#store.order+1]=id end
end
-- 子路径的 meta 在第一次经过时算好 id，之后的每次 set 不再拼字符串。
local function metaFor(group,mode,path)
 if #path==0 then return {group=group,mode=mode,path=path} end
 return {group=group,mode=mode,path=path,id=pathKey(group,mode,path)}
end
-- nil mode 不能做表键；用 false 当哨兵（注意别写 a and false or b，那样会落回 nil）。
local function modeSlot(mode)
 if mode==nil then return false end
 return mode
end
-- 4.5：把「刚刚写进档案的值」同步进 VM 里的 ProjectWZMSavedEquipment。
-- 这份表以前只在启动时生成一次，于是：选完角色/配装 -> 2 秒后大厅菜单重建 ->
-- reapply 拿旧表把新选择又写回去（表现就是「过一会变回之前的人物」），
-- 而重启后又正常。同步之后，reapply 永远是写「最新一次选择」。
-- rows 缓存只按 group/mode 存行引用（最多几组），避免每次 set 都遍历行表。
local function savedRow(group,mode)
 local byGroup=store.rows[group]
 if not byGroup then byGroup={} store.rows[group]=byGroup end
 local mk=modeSlot(mode)
 local hit=byGroup[mk]
 if hit then return hit end
 local rows=rawget(_G,"ProjectWZMSavedEquipment")
 if type(rows)~="table" then return nil end
 for i=1,#rows do
  local row=rows[i]
  if row.group==group and row.mode==mode then byGroup[mk]=row return row end
 end
 return nil
end
local function saveSet(group,mode,path,value)
 local row=savedRow(group,mode)
 if not row then
  -- 本会话第一次写这个 group/mode：必须建行。否则 reapply 只遍历已有行，
  -- 新组/新模式的叶子永远补不回去（菜单重建会把引擎重读成默认值）。
  local rows=rawget(_G,"ProjectWZMSavedEquipment")
  if type(rows)~="table" then return end
  row={group=group,mode=mode,t={}}
  rows[#rows+1]=row
  store.rows[group][modeSlot(mode)]=row
 end
 if type(row.t)~="table" then row.t={} end
 local node=row.t
 for i=1,#path-1 do
  local k=path[i]
  local nx=node[k]
  if type(nx)~="table" then
   -- 同一个 accessor 既可能有叶子值、又可能有子字段（$v 与子键并存，
   -- 树格式和 nodeLua/walk 都支持）。标量父节点第一次被扩展时必须把原值
   -- 留在 $v 里，否则「先写父、后写子」这条顺序会把父值静默丢掉。
   if nx~=nil then nx={["$v"]=nx} else nx={} end
   node[k]=nx
  end
  node=nx
 end
 local key=path[#path]
 local cur=node[key]
 if type(cur)=="table" then cur["$v"]=value else node[key]=value end
end
local function record(meta,value)
 if store.restoring or not allowed[meta.group] then return end
 local enc=scalar(value)
 if not enc or not meta.id then return end
 -- NonGame is restricted to equipment-related fields, not progression data.
 if meta.group==CoD.StatsGroup.NonGame then
  local key=tostring(meta.path[1]):lower()
  local persist = key:find("operator") or key:find("loadout") or key:find("customization")
    or key:find("weapon") or key:find("killstreak") or key:find("streak")
    or key:find("execution") or key:find("finishing") or key:find("equipment")
  if not persist then return end
 end
 -- 这一格刚被玩家/UI 写过：回放时绝不能用旧值把它盖回去。
 store.live[meta.id]=true
 if store.seen[meta.id]==enc then return end
 store.seen[meta.id]=enc
 saveSet(meta.group,meta.mode,meta.path,value)
 queueLeaf(meta.group,meta.mode,meta.path,value)
end
local track
track=function(node,meta)
 if type(node)~="userdata" then return end
 -- 同一个 userdata 已经按同一条路径登记过：直接返回。
 -- 旧版每次读子字段都新建 path 表 + meta 表，选枪界面一屏就要读几百个字段，
 -- 这些短命表就是「翻配装翻久了开始掉帧」的主要来源。
 if store.nodes[node]==meta then return end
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
     if result~=false then
      -- 读回引擎真正存下的值，但只在类型相同时采用它：
      -- 引擎会把 "1072" 解析成索引 363，直接存 363 就换了皮肤。
      local ok,canon=pcall(eqGet,target)
      record(info,(ok and canon~=nil and type(canon)==type(newValue)) and canon or newValue)
     end
     return result
    end
   elseif type(value)=="userdata" and (type(key)=="string" or type(key)=="number") then
    -- 子路径按 (父节点, 键) 缓存：命中时零分配。
    local kids=info.kids
    if not kids then kids={} info.kids=kids end
    local cm=kids[key]
    if not cm then
     local path={}
     for i=1,#info.path do path[i]=info.path[i] end
     path[#path+1]=key
     cm=metaFor(info.group,info.mode,path)
     kids[key]=cm
    end
    track(value,cm)
   end
  end
  return value
 end
end
local originalIO=PLAYER_DATA.IO
-- root meta 按 group/mode 缓存：PLAYER_DATA.IO 在选枪/翻配装时每屏调几百次，
-- 旧版每次新建一张 {group,mode,path} 表，track 的 store.nodes[node]==meta 早退
-- 永远不成立，于是每调一次都要 debug.getmetatable + 查 store.metas。
local function rootMeta(group,mode)
 local byGroup=store.roots[group]
 if not byGroup then byGroup={} store.roots[group]=byGroup end
 local mk=modeSlot(mode)
 local meta=byGroup[mk]
 if not meta then meta={group=group,mode=mode,path={}} byGroup[mk]=meta end
 return meta
end
PLAYER_DATA.IO=function(controller,group,mode,...)
 local node=originalIO(controller,group,mode,...)
 if controller==0 and allowed[group] and node then track(node,rootMeta(group,mode)) end
 return node
end
-- 树形重放：父节点先写、叶子后写，天然没有「父节点把先还原好的叶子冲掉」的问题。
-- 4.5：内层不再用 pcall(function() ... end)。1371 个叶子 × 3 次 = 每轮四千多个
-- 闭包，选枪/翻配装时菜单一次次重建，这些闭包就是「越玩越卡」的 GC 来源。
-- 写一格：按引擎当前类型对齐 -> 写 -> 读回。引擎把值规范化成别的类型时
-- （界面传 "1072"、引擎存 1072），以引擎为准，并让存档跟着自愈。
local function writeLeaf(obj,value,path,group,mode,deadline,repair)
 local sok,cur=pcall(eqGet,obj)
 -- 相等就跳过：绝大多数叶子都在这里结束，不分配路径字符串、不写引擎。
 if sok and cur~=nil and tostring(cur)==tostring(value) then
  store.skipped=store.skipped+1 return 0,nil
 end
 -- 这一格在本次会话里已经被玩家/界面写过：旧存档不许盖回去。
 if repair and store.live[pathKey(group,mode,path)] then store.skipped=store.skipped+1 return 0,nil end
 if deadline and os.clock()>deadline then store.deferred=store.deferred+1 return 0,nil end
 local ok=pcall(eqSet,obj,value)
 if not ok then store.mismatch=store.mismatch+1 return 0,nil end
 -- 写完读回，只按「字符串化相等」判定：引擎把 "1072" 读成 363，
  -- 这种等价不算失败，也不把 363 写回存档。
 local vok,back=pcall(eqGet,obj)
 if vok and tostring(back)==tostring(value) then store.written=store.written+1 return 1,nil end
 store.mismatch=store.mismatch+1
 return 0,nil
end
local function applyTree(node,obj,path,depth,group,mode,deadline,repair)
 if type(node)~="table" or depth>32 then return 0 end
 local n=0
 local own=node["$v"]
 if own~=nil then
  local n2,canon=writeLeaf(obj,own,path,group,mode,deadline,repair)
  n=n+n2
  if canon~=nil then node["$v"]=canon end
 end
 for k,child in pairs(node) do
  if k~="$v" then
   local ok,nxt=pcall(eqIndex,obj,k)
   if ok and nxt~=nil then
    path[#path+1]=k
    if type(child)=="table" then
     n=n+applyTree(child,nxt,path,depth+1,group,mode,deadline,repair)
    else
     -- 叶子是标量：必须真的写进去。先读回当前值，一样就跳过：
     -- 引擎档案里本来就对的值不再写一遍，补写不会按住主线程。
     local n2,canon=writeLeaf(nxt,child,path,group,mode,deadline,repair)
     n=n+n2
     if canon~=nil then node[k]=canon end
    end
    path[#path]=nil
   end
  end
 end
 return n
end
local function restoreAll(deadline,repair)
 local leaves=0
 store.restoring=true
 for _,row in ipairs(rawget(_G,"ProjectWZMSavedEquipment") or {}) do
  if allowed[row.group] and type(row.t)=="table" then
   local ok,got=pcall(function()
    local node=PLAYER_DATA.IO(0,row.group,row.mode)
    if not node then error("Equipment group unavailable") end
    return applyTree(row.t,node,{},0,row.group,row.mode,deadline,repair)
   end)
   if ok then store.restored=store.restored+1 leaves=leaves+(tonumber(got) or 0)
   else store.failed=store.failed+1 end
  end
 end
 store.restoring=false
 store.applied=leaves
 return leaves
end
-- 只有进程里第一次引导才整体写回；后续 VM 只装钩子，等大厅重建时按需补写。
if not alreadyApplied then restoreAll() end
-- 补写入口（大厅菜单出现时调用，不在开局调用栈里）：
-- 先读回比对，只写不一致的字段；再给 30ms 预算，超出的记 deferred 下次再来，
-- 绝不在主线程上长阻塞。
store.reapply=function()
 if store.restoring then return -1 end
 -- 对局中 / 加载中一律不写档案。这里原来会在每次大厅菜单重建时无条件重放，
  -- 1371 个字段写进正在建图的档案，是「选完配装进图就崩」最可疑的一条路径。
 local ms=rawget(_G,'ProjectWZMMatchStart')
 if type(ms)=='table' and ms.phase~='idle' then return -2 end
 local now=os.time()
 if store.lastApply and now-store.lastApply<2 then return -3 end
 store.lastApply=now
 store.skipped=0 store.deferred=0
 local n=restoreAll(os.clock()+0.03,true)
 rawset(_G,"ProjectWZMReapplyCount",n)
 return n
end
rawset(_G,"ProjectWZMReapplyEquipment",function() return store.reapply() end)
-- Prime the userdata metatable even when the saved profile is empty.
PLAYER_DATA.IO(0,LOADOUT.GetLoadoutStatsGroup())
store.drain=function()
 local n=#store.order
 if n==0 then return nil end
 local out={}
 for i=1,n do
  local id=store.order[i]
  out[i]=store.pending[id]
  store.pending[id]=nil
  store.queued[id]=nil
 end
 store.order={}
 return 'equipment-save:['..table.concat(out,',')..']'
end
store.stats=function()
 return {restored=store.restored,failed=store.failed,mismatch=store.mismatch,
         written=store.written,skipped=store.skipped,deferred=store.deferred}
end

end)() end
do local unused=(function()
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

end)() end
do local unused=(function()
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

end)() end
do local unused=(function()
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

end)() end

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
 native(Prefetch,"9b55c27cd76b4eea")("mainHub")
 native(CDNI,"6dd5cbe52b548a7e")()
 lab.streamingInitialized=true
end
-- Local map selection. Optional maps download only after explicit selection.
do local unused=(function()
-- Only maps whose zone files were found ready in the active 3.10 manifest.
-- Old desktop map-list entries are not valid mobile content references.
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
local mapPacksMerged=nil
-- 「已安装」是单调集合：装上就不再回退。旧版每次都用 JS 这一拍推来的 found 重建 packs，
-- 打完一局回大厅的那几拍 found 可能是 nil 或空表（安装器重扫），于是两张图当场变回「未安装」，
-- 再点一次安装又全变已安装 —— 就是玩家看到的那条。这里改成并集累积，永不缩。
local mapPacksKnown={}
local function mergeMapPacks()
 local found=rawget(_G,'ProjectWZMOldMapsFound')
 if type(found)=='table' then
  for i=1,#found do local r=found[i] if type(r)=='string' then mapPacksKnown[r]=true end end
 end
 local found={}
 for k in pairs(mapPacksKnown) do found[#found+1]=k end
 local names={mp_mgl_catedral='教堂',mp_mgl_luxury='酒店',mp_scrapyard_mobile='废料场',
              mp_mgl_shipment_iw9='货船',mp_shoothouse2_mobile='射击屋'}
 local mp=rawget(_G,'ProjectWZMMPMaps')
 local packs={}
 if type(mp)=='table' then
  local have={}
  for i=1,#mp do have[tostring(mp[i] and mp[i].ref)]=true end
  for i=1,#found do
   local ref=found[i]
   if type(ref)=='string' and names[ref] then
    packs[ref]=true
    if not have[ref] then mp[#mp+1]={ref=ref,name=names[ref]} have[ref]=true end
   end
  end
 end
 rawset(_G,'ProjectWZMMapPacks',packs)
 local lb=rawget(_G,'ProjectWZMLocalCustomization')
 if type(lb)=='table' then lb.mapPacks=packs end
 mapPacksMerged=found
end
mergeMapPacks()
rawset(_G,'__labMergeMapPacks',mergeMapPacks)
rawset(_G,'ProjectWZMMPModes',{
 {ref='war',name='团队死斗'},
 {ref='dom',name='占领'},
 {ref='koth',name='热点'},
 {ref='conf',name='击杀确认'},
 {ref='sd',name='爆破'},
 {ref='dm',name='个人竞技'},
 -- 另外 7 个照老外的多人模式表补上（他们的 MODEDESC 同一批 ref）。
 -- ref 是引擎的模式 id，和老外同源；能不能开起来要逐张图实测。
 {ref='gun',name='军备竞赛'},
 {ref='infect',name='亡者之袭'},
 {ref='arena',name='枪战对决'},
 {ref='ctf',name='夺旗'},
 {ref='grind',name='拾荒战'},
 {ref='hq',name='指挥部'},
 {ref='control',name='控制'}
})

-- Extend the original Select Mode button with local BR and Multiplayer choices.
local lab=ProjectWZMLocalCustomization
-- 上次点「选择模式」的结果（persistence 会把它恢复回来），交给诊断块写文件；读一次就清。
do local c=rawget(_G,'__labClickLog')
 if c~=nil then rawset(_G,'__labLastErr','click:'..tostring(c)) rawset(_G,'__labClickLog',nil) end end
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
 lab.combat=lab.combat or {god=0,dmg=1,fire=1,move=1,ammo=0,recoil=0}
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
     move=tonumber(c.move) or 1,ammo=tonumber(c.ammo) or 0,recoil=tonumber(c.recoil) or 0}
   rawset(_G,'ProjectWZMCombat',lab.combat)
  end
  if type(ss.map)=='string' and ss.map~='' then lab.selectedMap=ss.map end
  if type(ss.mpMode)=='string' and ss.mpMode~='' then lab.mpMode=ss.mpMode end
  if ss.squad==2 or ss.squad==3 or ss.squad==4 then lab.squadSize=ss.squad end
  if type(ss.difficulty)=='number' then lab.botDifficulty=ss.difficulty end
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
  -- 0 人机的私人大厅会被引擎当成「凑不齐人」：至少留一个对手。
  if (tonumber(lab.friendlyBots) or 0)+(tonumber(lab.enemyBots) or 0) < 1 then lab.enemyBots=1 end
  if type(ss.gfx)=='table' then
   local ro=rawget(_G,'ProjectWZMRendererOptions')
   if type(ro)=='table' then lab.rendererOptions=ro else lab.rendererOptions=lab.rendererOptions or {} end
   for k,v in pairs(ss.gfx) do if type(v)=='number' then lab.rendererOptions[k]=v end end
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
 local sig=table.concat({tostring((g or ro).shadow),tostring((g or ro).distant),tostring((g or ro).tex),
  tostring((g or ro).renderPct),tostring((g or ro).hz),tostring((g or ro).smooth),
  tostring((g or ro).game_visual_quality),tostring((g or ro).game_shadow_quality),
  tostring((g or ro).game_fov)}, '|')
 if rawget(_G,'__labGfxSig')==sig then return 'already' end
 rawset(_G,'__labGfxSig',sig)
 local set=nil
 for k,v in pairs(Dvar or {}) do if tostring(k):find('2414681ecab880f',1,true) then set=v break end end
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
lab.ensureLobby=function()
local lab=ProjectWZMLocalCustomization
if not lab or not lab.autoReady then return 'waiting-local-lobby' end
local function api(t,h)for k,v in pairs(t)do if tostring(k):find(h,1,true)then return v end end error(h)end
local flow=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
local top=LUI.FlowManager.GetStackTop(flow)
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
 pcall(function() alive=lab.mapChoiceButton:getParent()~=nil end)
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
rawset(_G,'ProjectWZMBRBots',{mp_mgl_verdansk=31,mp_mgl_escape4=48})
rawset(_G,'ProjectWZMBRLobby',{mp_mgl_verdansk=32,mp_mgl_escape4=50})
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
 local t=lab.selectionTrigger
 if not t then return end
 local title=find(t,'Title');if title then title:setText(name)end
 local subtitle=find(t,'Subtitle');if subtitle then subtitle:setText(mode..' | 选择模式')end
 -- 地图 dvar 只在真的换图时写。页面返回时 refresh 会被再调一次，
 -- 每次都重写地图会让引擎把配装按「另一个模式」重新读一遍 —— 表现就是
 -- 打开本地对局/高级选项再回大厅，背包变成另一套。
 if lab.lastMapDvar~=lab.selectedMap then
  lab.lastMapDvar=lab.selectedMap
  api(Dvar,'e3cb005036e0c0f')('#x3ef237da69bb64ef6',lab.selectedMap)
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
 local mod=rawget(_G,'ProjectWZMPageModule')
 if type(mod)=='table' and type(mod.build)=='function' then return mod end
 local src=rawget(_G,'ProjectWZMPageSource')
 if type(src)~='string' then return nil end
 local f=loadstring(src)
 if not f then return nil end
 local ok,loaded=pcall(f)
 if not ok or type(loaded)~='table' or type(loaded.build)~='function' then return nil end
 rawset(_G,'ProjectWZMPageModule',loaded)
 return loaded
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
  rawset(_G,'__labLastErr','sel:'..res)     -- 由泵带到 state.json 的 r，出包后 adb 直接读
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

end)() end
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
  local fn
  for k,v in pairs(cdni) do if tostring(k):find(tag,1,true) then fn=v end end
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
 for k,v in pairs(t) do if tostring(k):find(h,1,true) then return v end end
 error("Missing match binding "..h)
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
 team=tonumber(team) or HOST_TEAM
 local pinned,pinErr=pinHostTeam(team)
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
 if team~=2 then f,e=theirs,mine end
 local ok=pcall(function()
  setCount(Lobby.BotTeams.FFA,0)
  setCount(Lobby.BotTeams.Friendly,f)
  setCount(Lobby.BotTeams.Enemy,e)
  -- 引擎档位只有 0..3（老外 defaultLua:905-906 一律 min(d,3)），超出的不往里写。
  local d=math.min(tonumber(state.difficulty) or 0,3)
  setSkill(Lobby.BotTeams.Friendly,d)
  setSkill(Lobby.BotTeams.Enemy,d)
 end)
 state.botPlan={host=team,mine=mine,theirs=theirs,friendly=f,enemy=e,ok=ok,pinned=pinned}
 return "bots:team="..team..":mine="..mine.."/theirs="..theirs..":pin="..tostring(pinned)..(pinErr and ("/"..tostring(pinErr)) or "")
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
 state.map=selection.selectedMap
 state.squadSize=selection.squadSize
 state.teamSize=selection.teamSize or 6
 state.mode="br"
 for _,m in ipairs(ProjectWZMMPMaps or {})do if m.ref==state.map then state.mode=selection.mpMode or "war" end end
 local valid=state.mode=="br" and (state.map=="mp_mgl_escape4" or state.map=="mp_mgl_verdansk")
 for _,m in ipairs(ProjectWZMMPModes or {})do if m.ref==state.mode then valid=true end end
 if not valid then return false end
 -- 难度量表按老外（defaultLua:736-738 / 877 / 905-906、gfx:1931）：BR 难度 0..4
 -- （0 RECRUIT / 1 REGULAR / 2 HARDENED / 3 VETERAN / 4 ELITE），**写给引擎的一律 min(d,3)**。
 -- Lobby 的机器人难度只认 0..3；4=ELITE 是原生导演（brd_set_diff）另加的一层，不是引擎档位。
 -- 旧版把页面 0..3 放大成 0/2/4/6 直接写 Lobby，等于喂了 4 和 6 两个越界值。
 -- 页面接口不变（仍是 0..3）；selection.brDifficulty 若存在则优先（留给以后 BR 难度单独一档）。
 state.brDifficulty=tonumber(selection.brDifficulty) or tonumber(selection.botDifficulty) or 4
 if state.brDifficulty<0 then state.brDifficulty=0 elseif state.brDifficulty>4 then state.brDifficulty=4 end
 state.difficulty=state.brDifficulty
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
 -- 局域网主机：人机按 LAN 的 0/4/8 铺，剩下的槽位留给真人加入（12 人 SystemLink 局）。
 -- 0 个就是纯 PvP，所以下面的「至少一个人机」兜底必须绕开这个模式。
 if selection.gameMode=="lan" then
  local lb=tonumber(selection.lanBots) or 4
  if lb<0 then lb=0 elseif lb>10 then lb=10 end
  ff=math.floor(lb/2) ee=lb-ff
  selection.isLanHostMatch=true
 else
  selection.isLanHostMatch=false
 end
 if state.mode~="br" and selection.gameMode~="lan" and ff+ee<1 then ff=0 ee=1 end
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
  for _,pack in ipairs(n(CDNI,"54a1c71f3a918166")()) do if pack.type==4 and tostring(pack.map):find("43f09a1075a2731e",1,true)then seen[#seen+1]=tostring(pack.status)
    local tot=tonumber(pack.totalSize) or 0
    local got=tonumber(pack.downloadedSize) or 0
    if pack.status>=3 and (tot==0 or got==0 or got>=tot*0.999) then installed=true end end end
  rawset(_G,'ProjectWZMVerdanskLog',(installed and 'ready' or 'not-ready')..' status='..table.concat(seen,','))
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
 if state.mode~="br" then assignBots(state.botFriendly,state.botEnemy) end
 ProjectWZMSetLocalMode()
 -- ⚠ 这三行是「把本机变成 SystemLink 主机」，老外只在 lanHost 里调（gfx.txt:921-936）；
 -- 本地对局不调。旧版无条件执行，BR 房间协商长，主机就被当成访客 →
 -- 点开始一直停在「正在等待主机」（gfx.txt:912-916 记着这版 AreWePrivatePartyHost 没注册）。
 if selection.gameMode=="lan" then
  Lobby.SetupSystemLinkDvars()
  n(Engine,"b81a5136c5503e4")(CoD.GetMPSystemLinkCfg(),0)
  n(Social,"4cffbe37f5e69bb")(0,"SystemLinkMenu PostLoadFunc")
 end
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
  return "local-play:ready-again"
 end
 local flow=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
 local top=LUI.FlowManager.GetStackTop(flow)
 if not top or not top.menu or top.name~="MainMenuMobile" then return end
 local menu=top.menu
 local layout=menu.MobileMainHubLayout
 local panel=layout and layout.MobilePlayPanel
 local button=panel and panel.MobilePlayButton
 if not button then return "local-play:waiting-button" end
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
  button:registerEventHandler("button_action",function() return start(menu) end)
  button:registerEventHandler("button_action_disable",function() return start(menu) end)
  button:SetButtonDisabled(false)
  state.button=button
  return "local-play:bound"
 end
 if state.phase=="create" then
  -- This dvar supplies the host's actual player limit (default 16).
  n(Dvar,"2414681ecab880f")("#x3818c699a5caaee4f",state.playerCount)
  state.phase="start"
  -- 第 6 段 = BR 难度（0..4，4 = ELITE）：战区导演 labbrdir 只认这一段（不喂 playerCount，
  -- 它不夹范围，48 会被当成难度 48 → 永久 ELITE）。模板只读 parts[1..4]，多一段不影响。
  return "local-create-match-lobby:"..state.map..":"..state.squadSize..":"..state.playerCount..":"..(state.thirdPerson and "1" or "0")..":"..tostring(state.brDifficulty or state.difficulty or 0)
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
    setLoot('#x3add02e4fff48882f','mp/loot/br/resurgence_mgl/loot_table_zones.csv')
   elseif state.map=='mp_mgl_verdansk' then
    setLoot('#x3add02e4fff48882f','mp/loot/br/horizontal/loot_table_zones.csv')
   end
   -- 老外 defaultLua:739-741 / 870：BR 子模式写在字符串 dvar #x37611a2790a0bf7fe 上
   -- （'resurgence_mgl' = 队友存活时的复活倒计时 + 跳伞再部署、没有古拉格；'' = 经典古拉格）。
   -- 3.10 国服上这一项我们没有任何 runtime 证据（尤其「写空串」是否等于「不写」），
   -- 所以只在页面显式给了 lab.brResurgence（数字）时才写，默认一个字节都不动。
   if lab.brResurgence~=nil then
    local res=(tonumber(lab.brResurgence) or 0)~=0
    setLoot('#x37611a2790a0bf7fe',res and ((rawget(_G,'ProjectWZMBRResurgence') or {})[state.map] or '') or '')
   end
   assignBrBots(state.playerCount)
   else
    assignBots(state.botFriendly,state.botEnemy)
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
end)
lab.matchInstalled=true
return "Local Play handler ready"

end)() end

-- 局域网主机（老外 gfx.txt:921-936 的 G.lanHost / G.lanStop，逐条对过来）：
-- 引擎自己的 SystemLink 大厅服务器就是主机：SetupSystemLinkDvars（含本机 SystemLink 配置）
-- -> xstartprivateparty（开 private party）-> xstartlobby（大厅服务器开始应答别人的 LAN 搜索）。
-- 停止主机按老外 2026-12-05 的结论：**不再发 xstopprivateparty**（它会连主机自己的 party 一起停掉，
-- 访客留在旧大厅里出不来），只清本地标记；真离开大厅时引擎自己散。
-- 放在 match handler 的 IIFE 之外：那个块在 lab.matchInstalled 之后会直接 return，
-- 主机按钮不能因此消失（VM 重推一次就没了）。
do
 local function consoleEx(tag)
  local t=rawget(_G,'Engine')
  if type(t)=='table' then for k,v in pairs(t) do if tostring(k):find(tag,1,true) then return v end end end
  return nil
 end
 rawset(_G,"ProjectWZMLanHost",function()
  local ok,err=pcall(function()
   local ready=rawget(_G,'ProjectWZMSystemLinkReady')
   if type(ready)=='function' then local o,e=pcall(ready) if not o then error(e) end end
   local ex=consoleEx('b81a5136c5503e4')
   if type(ex)~='function' then error('no engine console') end
   ex('xstartprivateparty',0)
   ex('xstartlobby',0)
  end)
  rawset(_G,"ProjectWZMLanHosting",ok and true or false)
  rawset(_G,"ProjectWZMLanHostErr",ok and nil or tostring(err))
  return ok,err
 end)
 rawset(_G,"ProjectWZMLanStop",function()
  rawset(_G,"ProjectWZMLanHosting",false)
  rawset(_G,"ProjectWZMLanHostErr",nil)
  return true
 end)
end

-- ===========================================================================
-- 4.2：引导结束，切成「引擎自驱」
--   __labTick 由引擎自己的 UI 定时器调用（root:Wait(600)），常态逻辑在这里跑；
--   __labPump 由桥调用，只把待办（画质/陀螺仪/配装/日志）交给 JS。
--   两者都不再经过 loadstring：主体只解析过一次。
-- ===========================================================================
local function labTick()
 local ok,err=pcall(function()
  local manager=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
  local top=LUI.FlowManager.GetStackTop(manager)
  -- 栈顶变化才记一条：退局回大厅那一刻栈顶从局内菜单变回 MainMenuMobile / 空。
  -- 菜单重新压栈时引擎会新建一个 fenced 菜单项。fence 不打穿，top.menu 永远是 nil，
  -- 表现就是「回到大厅是空场景」。4.1b 靠每次 LoadFile('MainMenuMobile') 触发 prepare()
  -- 兜住这个；4.2 不再重载菜单，改由 tick 直接打穿 fence（更便宜，也不重建菜单）。
  local function openFence(name)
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
  if top and top.name and top.menu==nil then openFence(top.name) end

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
     pcall(openFence,name)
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
   local okL,st=pcall(en)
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
    if ms.armT>=3 then ms.phase='startPending' ms.pendingAt=os.time() end
   end
  end
  -- 画质 dvar：渲染器初始化会盖掉第一遍，这里在 UI 起来之后补写一次。
  local ag=rawget(_G,'__labApplyGfx')
  if type(ag)=='function' then
   local okG,stG=pcall(ag)
   local status=okG and stG or ('error:'..tostring(stG))
   rawset(_G,'__labGfxApplyStatus',status)
   if not okG then rawset(_G,'__labLastErr','gfx:'..tostring(stG)) end
  end
  -- 名字只在变化时写一次。旧版读的是 _G.__labNameApplied，而写入方设的是 lab 表字段，
  -- 全局永远是 nil，于是每个 tick 都重写一遍。
  local an=rawget(_G,'__labApplyName')
  local wantName=rawget(_G,'ProjectWZMLabPlayerName')
  if type(an)=='function' and wantName and lab.appliedName~=wantName then
   pcall(an,wantName)
   lab.appliedName=wantName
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
 end)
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
Lab={}                                            -- 老外的 G（gfx.lua:195）；前向声明在上面的 __labApplyGfx 之前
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
function LabHud.brLayout(root)
  local fs = root and root.static and root.static.fullscreen
  if not fs then
    local function find(e, id, d)
      if d > 3 or not e then return nil end
      if tostring(e.id) == id then return e end
      local c = e:getFirstChild()
      while c do
        local r = find(c, id, d + 1)
        if r then return r end
        c = c:getNextSibling()
      end
      return nil
    end
    fs = root and find(root, 'fullscreen', 0)
  end
  if not fs then return false end
  local kids = {}
  local c = fs:getFirstChild()
  while c do
    local id = tostring(c.id)
    if kids[id] == nil then kids[id] = c end
    c = c:getNextSibling()
  end
  if kids.BRMinimapWrapper == nil then return false end          -- 不是 BR HUD
  local ok, _, _, RW, RH = pcall(function() return LUI.primaryRoot:getRect() end)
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
        local ok2, x1, y1, x2, y2 = pcall(function() return e:getRect() end)   -- getRect 是没缩放的框
        if ok2 and x1 then
          local w, h = (x2 - x1) / k, (y2 - y1) / k
          local wl, wt = p[2] + w * sc / 2 - w / 2, p[3] + h * sc / 2 - h / 2
          if math.abs(x1 / k - wl) > 2 or math.abs(y1 / k - wt) > 2 then
            local l, t = wl - vw / 2, wt - 540
            pcall(function()
              e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, l * _1080p, (l + w) * _1080p, t * _1080p, (t + h) * _1080p)
            end)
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
   if LabHud.note ~= 'no-conditions' then LabHud.note = 'no-conditions' rawset(_G, '__labHudNote', 'w=' .. tostring(want) .. ';no-conditions') end
   return
  end
  local ok, inGame = pcall(C.InGame)
  if not ok or not inGame then
   if LabHud.note ~= 'out' then LabHud.note = 'out' rawset(_G, '__labHudNote', 'w=' .. tostring(want) .. ';out') end
   LabHud.built = nil LabHud.calm = 0 LabHud.consoleBuilt = nil return
  end
  local HM = rawget(_G, 'LUI').HudManager
  local okI, hm = pcall(HM.GetInstance)
  if not okI then return end
  hm = okI and hm or nil
  local h = hm and (hm.activeHud or hm.activeHUD)
  local hid = h and tostring(h.id) or ''
  local key = tostring(want) .. tostring(hm)
  -- 一次性现场证据：局内哪一步不满足（CONDITIONS / HudManager / 当前 HUD id / 重建计数）。
  -- 由泵带回日志，出包后 adb 直接读；状态不变不重复写。
  local note = 'w=' .. tostring(want) .. ';g=1;hm=' .. tostring(hm ~= nil) .. ';id=' .. hid ..
   ';m=' .. tostring(inMenu and true or false) .. ';c=' .. tostring(LabHud.calm)
  if LabHud.note ~= note then LabHud.note = note rawset(_G, '__labHudNote', note) end
  if want and hid == 'MobileVirtualGamepad' then
    -- 主机版要的就是 BR 排版；认出 BR 后不再重建（重建出来的还是同一个手游 BR HUD）。
    local br = LabHud.brLayout(h)
    if br and not LabHud.layoutDone then
      LabHud.layoutDone = true
      rawset(_G, '__labHudNote', 'BR console layout applied')
    end
    if br or LabHud.noConsole then LabHud.built = key LabHud.consoleBuilt = true return end
  elseif want and hid ~= '' then
   LabHud.built = key LabHud.consoleBuilt = true return          -- 已经是主机 HUD
  end
  -- 手游 HUD 是引擎默认：want=false 时绝不主动 CloseHud/CreateHud（旧版每局白重建一次，
  -- 而连杀奖励的平板/滚轮就挂在这套 HUD 上）。只有本局曾经切成主机版，才重建一次还原。
  if not want and not LabHud.consoleBuilt then LabHud.calm = 0 return end
  if inMenu then LabHud.calm = 0 return end
  LabHud.calm = LabHud.calm + 1
  if LabHud.calm < 5 then return end
  if not hm or LabHud.built == key then return end
  LabHud.built = key
  local okR, err = pcall(function() hm:CloseHud() hm:CreateHud() end)
  if not okR then
    LabHud.fails = (LabHud.fails or 0) + 1
    LabHud.built = nil
    -- 老外同样的收尾：失败 20 次就认账，不再每拍重试（重试本身会卡主线程）。
    if LabHud.fails > 20 then LabHud.built = key end
    if LabHud.fails <= 3 then rawset(_G, '__labHudNote', 'hud rebuild failed: ' .. tostring(err)) end
  else
   LabHud.consoleBuilt = want and true or nil
  end
end

rawset(_G, '__labHudTick', LabHud.tick)
if not pcall(LabHud.install) then rawset(_G, '__labHudNote', 'hud install failed') end

-- gfx.lua:5515-5517 的门控 + 781-786 的取栈顶 + 5568 的调用点。
local function Lab_LobbyTick()
 local lui=rawget(_G,'LUI')
 if type(lui)~='table' or lui.primaryRoot==nil then return end
 local fm=lui.FlowManager
 if type(fm)~='table' or type(fm.GetFlowManager)~='function' or type(fm.GetStackTop)~='function' then return end
 local flow=fm.GetFlowManager(lui.primaryRoot)
 if not flow then return end
 local top=fm.GetStackTop(flow)
 if not top or not top.menu then return end              -- 菜单栈为空：本拍什么都不做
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
local function labHookTick()
 local function findById(root,id)
  local function rec(e,d)
   if d>7 then return nil end
   local c=nil pcall(function() c=e:getFirstChild() end)
   local n=0
   while c and n<160 do
    n=n+1
    local cid=nil pcall(function() cid=c.id end)
    if cid==id then return c end
    local r=rec(c,d+1)
    if r then return r end
    local nx=nil pcall(function() nx=c:getNextSibling() end)
    c=nx
   end
   return nil
  end
  return rec(root,1)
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
 local L=rawget(_G,'LUI')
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
   local set=nil skill=nil
   for k,v in pairs(Lb) do
    local s=tostring(k)
    if s:find('e91bda4a0c29fab',1,true) then set=v end
    if s:find('398f97ff7edb8b4',1,true) then skill=v end
   end
   if type(set)~='function' then return 'no-setter' end
   -- 阵营由 party 决定；起图前用 party_requestTeam 钉住（见 pinHostTeam）。
   -- 玩家那一队（team 2 = Friendly）拿我方人数，对面（team 1 = Enemy）拿敌方人数。
   -- 页面「你的阵营」优先（2 特别小组 / 1 战术核心），没设过才退回上次钉住的值。
   local labCfg=rawget(_G,'ProjectWZMLocalCustomization')
   local team=tonumber(labCfg and labCfg.side) or tonumber(rawget(_G,'ProjectWZMHostTeam')) or 2
   if team~=1 and team~=2 then team=2 end
   local pin=rawget(_G,'__labPinHostTeam')
   local pinned,pinErr=false,nil
   if type(pin)=='function' then pinned,pinErr=pin(team) end
   local teams=Lb.BotTeams
   if type(teams)~='table' then return 'no-teams' end
   local fff,eee=fn,en
   if team~=2 then fff,eee=en,fn end
   -- 老外 defaultLua:905-906：引擎档位一律 min(d,3)（5=REALISTIC 也落 3）。
   local d=tonumber(rawget(_G,'ProjectWZMMatchDifficulty')) or 0
   if d<0 then d=0 elseif d>3 then d=3 end
   pcall(function()
    set(teams.FFA,0) set(teams.Friendly,fff) set(teams.Enemy,eee)
    if type(skill)=='function' then skill(teams.Friendly,d) skill(teams.Enemy,d) end
   end)
   rawset(_G,'ProjectWZMTeamPlan',{host=team,mine=fn,theirs=en,friendly=fff,enemy=eee,pinned=pinned})
   return 'bots:team='..team..':f='..tostring(fff)..'/e='..tostring(eee)..'/pin='..tostring(pinned)..(pinErr and ('/'..tostring(pinErr)) or '')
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
 local fm=L.FlowManager
 local ok,top=pcall(function() return fm.GetStackTop(fm.GetFlowManager(L.primaryRoot)) end)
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
  -- openTab 定义在本函数后面（2218 行）：直接引用会被 Lua 解析成未定义的全局，
  -- PC hub 的「地图 / 模式」点了就成了「按了没反应」。改成运行期从 _G 取。
  local function openPageTab(tab)
   local f=rawget(_G,'__labOpenPageTab')
   if type(f)=='function' then f(tab) end
  end
  local function openKind(kind)
   openPageTab(TAB_OF[kind] or 'basic')
  end
  if not menu.__labPcHub then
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
    side=function() return tonumber(lab.teamSide) or 0 end,
    sideSet=function(s) lab.teamSide=tonumber(s) or 0 end,
    section=function() return lab.section end,
    name=function() return tostring(lab.playerName or '') end,
   }
   local okHub,hub=pcall(pm.buildHubPC,menu,deps)
   if okHub and hub then menu.__labPcHub=hub
   else rawset(_G,'__labLastErr','pchub:'..tostring(hub)) end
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
  -- 菜单重建 = 引擎按自己的默认值重读了一遍画质/配装：两样都要再补一次。
  rawset(_G,'__labGfxSig',nil)          -- 下一次大厅 tick 重新应用画质/平滑
  rawset(_G,'__labDshaTicks',0)
  -- 菜单重建 = 引擎按自己的默认值重读了一遍档案，配装必须补写一次（5.0 线就是在这里删的，
  -- 代价是「进过设置页/重载大厅就变回默认配装」）。store.reapply 自带 phase=='idle' 守卫
  -- （对局/建图中一律不写）、2 s 节流和 30 ms 预算，不会把正在建图的档案按住。
  do
   local rep=rawget(_G,'ProjectWZMReapplyEquipment')
   if type(rep)=='function' then pcall(rep) end
  end

 end
 -- 已绑定且菜单没换：除了每 20 拍（约 8 秒）补一次文案，不再遍历菜单树。
 -- 旧版每拍都从大厅根节点递归找 StoreButton，200 多个子节点 × 7 层，是泵里最贵的一段。
 local tick=(rawget(_G,'__labSbTick') or 0)+1
 rawset(_G,'__labSbTick',tick)
 if rawget(_G,'__labSbBound') and (tick%20)~=0 then
  -- 引擎自己会把这个按钮的文字改回去（看到的是个计数），所以每拍用缓存引用再写一次；
  -- 不重新走树（那才是贵的部分），菜单一换就把缓存丢掉。
  local l=rawget(_G,'__labSbLabel')
  if l then pcall(function() l:setText('选项') end) end
  return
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
  pcall(function() lb:SetAlpha(1) end)
  -- 两个字比四个字稳（四字会把按钮挤满），字号提到 32、靠左。
  pcall(function() lb:setText('选项') end)
  pcall(function() lb:SetFontSize(32*_1080p) end)
  pcall(function() lb:SetAlignment(LUI.Alignment.Left) end)
 end
 local ic=findById(sb,'Icon')
 if ic then pcall(function() ic:SetAlpha(0) end) end
 -- ==== 大厅排版用的公共件 ====
 local function pageMod()
  local m=rawget(_G,'ProjectWZMPageModule')
  if type(m)=='table' then return m end
  local src=rawget(_G,'ProjectWZMPageSource')
  if type(src)~='string' then return nil end
  -- 诊断：loadstring / 执行失败的原因走 __labLastErr（泵带回 state.json 的 r，出包后 adb 直接读）。
  -- 以前写的是 ProjectWZMDevErr —— 那个全局没有任何读者，是上一轮定位时留下的死代码，已删。
  local f,err=loadstring(src)
  if not f then rawset(_G,'__labLastErr','page-load:'..tostring(err)) return nil end
  local ok,mod=pcall(f)
  if ok and type(mod)=='table' then rawset(_G,'ProjectWZMPageModule',mod) return mod end
  rawset(_G,'__labLastErr','page-run:'..tostring(mod))
  return nil
 end
 local function defer(fn)
  if type(LUI.timer)=='function' then pcall(LUI.timer,0.01,fn) else pcall(fn) end
 end
 local function openTab(tab)
  defer(function()
   local l2=rawget(_G,'ProjectWZMLocalCustomization')
   if type(l2)=='table' then l2.pageTab=tab end
   if type(l2)~='table' or type(l2.openSelectionPage)~='function' then
    rawset(_G,'__labLastErr','opentab:no-lab')
    return
   end
   local ok,res=pcall(l2.openSelectionPage)
   res=(ok and tostring(res)) or ('ERR:'..tostring(res))
   if res~='page-opened' then rawset(_G,'__labLastErr','opentab:'..res) end
  end)
 end
 -- PC hub 的 deps 需要运行期拿到这个函数（定义位置在 PC hub 块之后），挂到 _G 上。
 rawset(_G,'__labOpenPageTab',openTab)
end
-- 错误监视：任何一拍里的 Lua 错误都带 traceback 抛出去，由 harness 写进 state.json 的 r。
-- 这是诊断插桩（定位完删），不是兜底：不吞错、不改流程，只是让错因可见。
local function labErr(e)
 return tostring(e)..'\n'..tostring(debug.traceback('',2)):gsub('\n','  |  ')
end
rawset(_G,'__labErr',labErr)
Lab_LobbyInit()
rawset(_G,'__labHookTick',function() xpcall(labHookTick, labErr) end)
pcall(labHookTick)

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
 -- 开局状态机整体放回桥接上下文（4.1b 就是在这里跑的）：
 -- button:SetButtonDisabled(false) 会同步派发事件，在大厅菜单计时器里做这件事，
 -- 引擎会把开局排进队列然后没人处理 —— 表现就是「开始游戏点了没反应」。
 local ms0=rawget(_G,'ProjectWZMMatchStart')
 if type(ms0)=='table' and ms0.phase=='startPending' then
  -- v4.1：写完规则/地图 dvar 后要等主机把配方发布出去再起图。立刻
  -- StartPrivateMatch 时引擎读到的还是旧状态，佛丹斯科会报 DEV ERROR 72232 并崩溃。
  if (os.time()-(ms0.pendingAt or 0))<1 then return 'local-play:waiting-party' end
  local _plan=nil
  if ms0.mode=='br' then
   local _br=rawget(_G,'ProjectWZMBrAssign')
   if type(_br)=='function' then local okp,rr=pcall(_br,ms0.playerCount) if okp then _plan=rr end end
  else
   local _ab=rawget(_G,'ProjectWZMBotAssign')
   if type(_ab)=='function' then local okp,rr=pcall(_ab,ms0.botFriendly,ms0.botEnemy) if okp then _plan=rr end end
  end
  -- 难度随一次开局固定下来：包装过的 BotAssign 在自己的上下文里读不到页面全局。
  rawset(_G,'ProjectWZMMatchDifficulty',ms0.difficulty)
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
 local mt=rawget(_G,'ProjectWZMMatchTick')
 if type(mt)=='function' then
  local okR,r=pcall(mt)
  if okR and r then return r end
 end
 if lab.pendingName then
  local nm=lab.pendingName lab.pendingName=nil
  return 'player-name:'..tostring(nm)
 end
 if lab.pendingGyro then
  lab.pendingGyro=nil
  local sm=tonumber(rawget(_G,'ProjectWZMGyroSmooth')) or 1
  -- 灵敏度交给游戏设置，载荷里只剩平滑。
  return 'gyro-cfg:'..string.format('{"smooth":%d,"amt":4.0}',sm)
 end
 if lab.pendingSensorHz then
  local h=lab.pendingSensorHz lab.pendingSensorHz=nil
  rawset(_G,'ProjectWZMSensorHz',h)
  return 'sensor-hz:'..tostring(h)
 end
 if lab.pendingRenderPct then
  local v=lab.pendingRenderPct lab.pendingRenderPct=nil
  return 'render-pct:'..tostring(v)
 end
 if lab.exportLogs then lab.exportLogs=nil return 'export-logs:' end
 if lab.pendingTextureQuality~=nil then
  local q=lab.pendingTextureQuality lab.pendingTextureQuality=nil
  return 'local-texture-quality:'..q
 end
  if lab.pendingVerdanskLog==nil then lab.pendingVerdanskLog=rawget(_G,'ProjectWZMVerdanskLog') end
  if lab.pendingVerdanskLog then
   local s=lab.pendingVerdanskLog lab.pendingVerdanskLog=nil
   rawset(_G,'ProjectWZMVerdanskLog',nil)
   return 'verdansk-gate:'..s
  end
  -- 设置持久化：页面每次改选择只置一个脏标记，这里统一序列化，
  -- 桥收到 settings-save: 之后写 local-settings.json。
  -- 经典地图安装：页面只置标记，泵把 'labominstall:<ref>' 交回桥（harness 的安装器认这个前缀）。
  if lab.pendingOldMap then
   local ref=lab.pendingOldMap lab.pendingOldMap=nil
   return 'labominstall:'..tostring(ref)
  end
  if lab.pendingSettings then
  lab.pendingSettings=nil
  local function js(s)
   return '"'..tostring(s or ''):gsub('[%z\1-\31\\"]',function(c) return string.format('\\u%04x',string.byte(c)) end)..'"'
  end
  -- 桥那头是 JSON.parse：这里必须输出合法 JSON（老版这段从来没被发出去过，
  -- 一旦按 Lua 表字面量发出去，设置会在 parse 处静默失败）。
  local counts={}
  for k,v in pairs(lab.brCounts or {}) do
   if type(v)=='number' then counts[#counts+1]=js(tostring(k))..':'..math.floor(v) end
  end
  local g=lab.rendererOptions or {}
  local gp={}
  local function gnum(key,src)
   local v=tonumber((g[src or key]))
   if v~=nil then gp[#gp+1]=js(key)..':'..string.format('%.4g',v) end
  end
  -- 设置页现在写的是老外那套 DISPLAY/IMAGE/DETAIL 的键（不止原来的八个），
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
   '"difficulty":'..(tonumber(lab.botDifficulty) or 0),
   '"thirdPerson":'..(lab.thirdPerson and 'true' or 'false'),
   '"thread":'..(tonumber(lab.threadOpt) or 0),
   '"friendly":'..(tonumber(lab.friendlyBots) or tonumber(rawget(_G,'ProjectWZMFriendlyBots')) or 5),
   '"enemy":'..(tonumber(lab.enemyBots) or tonumber(rawget(_G,'ProjectWZMEnemyBots')) or 6),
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
       ..',"ammo":'..(tonumber(c.ammo) or 0)..',"recoil":'..(tonumber(c.recoil) or 0)..'}'
    end)(),
  }
  return 'settings-save:{'..table.concat(parts,',')..'}'
 end
 if lab.persistence then
  -- v3.5 的一次性上报：restored/failed/mismatch 三个数进 state.json，
  -- 现场就能判断是“没采集到”还是“采集到但写不进去”。
  if not lab.persistenceProbe and type(lab.persistence.stats)=='function' then
   local s=lab.persistence.stats()
   lab.persistenceProbe='restored='..tostring(s.restored)..';failed='..tostring(s.failed)..';mismatch='..tostring(s.mismatch)
   return 'persistence-probe:'..lab.persistenceProbe
  end
  -- drain 是泵里唯一一处对"外部表字段"的直接调用：persistence 存在但 drain 没装上
  -- （旧 VM 的表、或块在装到一半被换掉）时，这里就是 "attempt to call a nil value"，
  -- 而泵一死整个 UI 就停摆。改成显式检查 + 报告，不再让一拍异常带走整条泵。
  if type(lab.persistence.drain)~='function' then
   rawset(_G,'__labLastErr','equip-drain-missing')
   lab.persistence=nil
  else
   local okD,pending=pcall(lab.persistence.drain)
   if not okD then
    rawset(_G,'__labLastErr','equip-drain:'..tostring(pending))
   elseif pending then return pending end
  end
 end
 -- 兜底：引擎定时器要是没在跑（菜单整体重建时 root 会换），这里补一次
 local beat=rawget(_G,'__labBeatCount') or 0
 if beat==(rawget(_G,'__labLastPumpBeat') or -1) then labTick() end
 rawset(_G,'__labLastPumpBeat',beat)
end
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
