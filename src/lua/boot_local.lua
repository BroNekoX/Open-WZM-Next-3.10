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
-- LAB_UI_PREPARE_END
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
