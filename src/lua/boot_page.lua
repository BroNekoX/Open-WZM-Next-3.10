-- 泵每拍调一次（大厅要把清单并进多人地图表），常量表不能跟着重建。
local MAP_PACK_NAMES={mp_mgl_catedral='教堂',mp_mgl_luxury='酒店',mp_scrapyard_mobile='废料场',
                      mp_mgl_shipment_iw9='货船',mp_shoothouse2_mobile='射击屋'}
-- 「还没有见过任何一份 found」的哨兵。found 为 nil 时 nil==nil 会被当成「没变」，
-- 第一次合并就被跳过了，所以初值不能是 nil。
local NO_FOUND={}
local mergedFound=NO_FOUND
local mergedN=-1
local function mergeMapPacks()
 local found=rawget(_G,'ProjectWZMOldMapsFound')
 -- 输入只有两样：harness 推来的 found（每次 push 换一张新表，内容没变不 push）
 -- 和已装集合的大小（只增，见 boot_equip 里「单调不缩」的说明）。两样都没变就直接返回：
 -- 旧版每拍重建 3 张表，其中一张是下面这张 9 元的常量表。
 if mergedFound==found and mergedN==mapPacksKnownN then return end
 mergedFound=found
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
 local names=MAP_PACK_NAMES
 local mp=rawget(_G,'ProjectWZMMPMaps')
 local packs={}
 if type(mp)=='table' then
  local have={}
  for i=1,#mp do have[tostring(mp[i] and mp[i].ref)]=true end
  for i=1,#known do
   local ref=known[i]
   if type(ref)=='string' and names[ref] then
    packs[ref]=true
    if not have[ref] then mp[#mp+1]={ref=ref,name=names[ref]} have[ref]=true end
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
   if ts==1 or ts==2 then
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
lab.ensureLobby=function()
local lab=ProjectWZMLocalCustomization
if not lab or not lab.autoReady then return 'waiting-local-lobby' end
local function api(t,h) local v=Lab.fn(t,h) if v==nil then error(h) end return v end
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
  local nm=Lab.cleanName(rawget(_G,'ProjectWZMLabPlayerName') or '')
  local json='{"content":'..RES.contentJson..',"menu":'..(stable and 'true' or 'false')..
   ',"name":"'..nm..'","set":{"map_detail_dl":"'..md..'"}}'
  if json~=RES.lastJson then
   RES.lastJson=json
   rawset(_G,'ProjectWZMResJson',json)
  end
 end
 Lab.tick.add('wzm-resource',resTick)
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
