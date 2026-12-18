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
