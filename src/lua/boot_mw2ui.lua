-- boot_mw2ui.lua —— PC UI 开启时挂载引擎自带的 MW22/COD19 原生 MPMainMenu。
--
-- runtime（OnePlus 9 / 3.10 CN，2026-12-25）：MainMenuMobile.menu 上 addElement 原生根可显示
-- 真正的 MW22 开始游戏/武器/特遣队员/自定义页；手机 MainMenuMobile 由原生布局隐藏，不叠加自绘页。
-- static：GameMenu 在包内无 registerType，但 PlayMenu 构造器可承担该 tab；Operators 的
-- OperatorExecutionButton 被 requires 映射到不存在的 module，实际构造器由
-- gunsmithprogressionbuttonhint 的 dump 注册，这里只修 MenuBuilder.LoadFile 的映射缺口。
-- 本段只写进程内状态，不写文件、不改 ABI；开关仍是设置里的 PC UI（lab.uiStyle == 'pc'）。
do
 local G=_G
 local M=rawget(G,'__labMw22Ui')
 if type(M)~='table' then
  M={state='idle',ticks=0,logs={},tabButtons={},tabIndex=0,scale=1.18}
  rawset(_G,'__labMw22Ui',M)
 end
 M.state='idle'
 M.root,M.menu,M.tabManager,M.tabRoute=nil,nil,nil,nil
 M.lastErr,M.lastLog=nil,nil
 M.logs={}
 M.tabButtons={}
 rawset(_G,'__labMw22NativeGate',true)

 local function log(msg)
  msg=tostring(msg)
  M.lastLog=msg
  M.logs[#M.logs+1]=msg
  if #M.logs>50 then table.remove(M.logs,1) end
 end

 -- 共享 pcall 目标：树遍历在活动期反复执行，避免每个节点新建访问器闭包。
 local function nodeId(w) return w.id end
 local function nodeType(w) return w._typeName end
 local function nodeInfo(w) return w._operatorInfo end
 local function nodeFirst(w) return w:getFirstChild() end
 local function nodeNext(w) return w:getNextSibling() end
 local function nodeVisible(w) return w:IsVisible() end
 local function nodeShow(w) w:SetVisible(true) end
 local function nodeHide(w) w:SetVisible(false) end
 local function nodeAlpha0(w) w:SetAlpha(0) end
 local function nodeAlpha1(w) w:SetAlpha(1) end
 local function tabCount(tm) return LUI.TabManager.GetNumTabs(tm) end
 local function tabCurrent(tm) return LUI.TabManager.GetCurrentTabIndex(tm) end

 local function maps()
  local B=rawget(G,'MenuBuilder')
  if type(B)~='table' or type(B.BuildRegisteredType)~='function' then return nil,nil,nil end
  local _,ctors=debug.getupvalue(B.BuildRegisteredType,1)
  local _,refs=debug.getupvalue(B.BuildRegisteredType,2)
  return B,ctors,refs
 end

 -- 只把缺失的 stem 映射到 dump 里实际注册 OperatorExecutionButton 的构造器；其余名字原样下传。
 local function loadHook(name,...)
  if name=='operatorexecutionbutton' then
   local B,ctors=maps()
   if type(B)~='table' or type(ctors)~='table' then return false end
   if type(ctors.gunsmithprogressionbuttonhint)~='function' then
    local prev=M.prevLoad
    if type(prev)=='function' then pcall(prev,'gunsmithprogressionbuttonhint') end
   end
   if type(ctors.gunsmithprogressionbuttonhint)=='function' then
    ctors.operatorexecutionbutton=ctors.gunsmithprogressionbuttonhint
    return true
   end
   return false
  end
  local prev=M.prevLoad
  if type(prev)=='function' then return prev(name,...) end
  return false
 end
 local function installLoadHook()
  local B=rawget(G,'MenuBuilder')
  if type(B)~='table' or type(B.LoadFile)~='function' then return false end
  if B.LoadFile~=M.loadHook then
   M.prevLoad=B.LoadFile
   M.loadHook=loadHook
   B.LoadFile=M.loadHook
  end
  return true
 end
 local function restoreLoadHook()
  local B=rawget(G,'MenuBuilder')
  if type(B)=='table' and M.loadHook~=nil and B.LoadFile==M.loadHook then
   B.LoadFile=M.prevLoad
  end
  M.loadHook=nil
 end
 installLoadHook()

 local LOAD={
  'playmenu','mpweaponmenu','mpoperatormenu','customizemenu','mpstoremenu','mpmainmenu',
  'mpweaponmenubuttons','customizemenubuttons','navigationarrow','menutab','menutitle',
  'genericiteminfo','itemdetails','horizontalminimalscrollbar','horizontalscrollbar',
  'verticalscrollbar','verticalminimalscrollbar','genericoptionbuttonbase','genericarrowbutton',
  'buttonsmalltall','buttonxlarge','dualmenubutton','playmenubutton','lobbyinspectbutton',
  'mousebuttonarea','genericbuttonbackground','genericbutton','textbutton',
  'operatorfactionsbackground','operatorfactionname','operatorfactionfavorite','operatorselectprompts',
  'factionswitchprompt','buttonoperatorselect','splitscreenoperator','bundleupsellbutton',
  'operatorunlockchallenge','solooperatorbio','operatorexecutionbutton','mpoperatormenubase',
  'gunsmithprogressionbuttonhint',
  'privatematchlobby','privatematchlobbyplaymenu','privatematchlobbybuttons',
  'privatematchlobbybuttonshorizontal','privatematchstartbutton','privatematchpopup',
  'privatematchpopupbuttons','gamesetup','gamesetupbots','gamesetupoptionsmenu',
  'gamesetupbuttonsbots','gamesetupbuttons','gamesetupdetails','gamesetupcategoryoptions',
  'gamemodebutton','customgamemodebutton','maps',
 }

 local function holdRefs()
  local B,ctors,refs=maps()
  if type(B)~='table' or type(ctors)~='table' or type(refs)~='table' then return false end
  for i=1,#LOAD do
   local n=LOAD[i]
   if type(ctors[n])~='function' then pcall(B.LoadFile,n) end
  end
  -- refs 会被引擎按拍递减；保持为 3，不累加。Operators 一旦失去 refs 会再次缺 ctor。
  for i=1,#LOAD do
   local n=LOAD[i]
   if type(ctors[n])=='function' then refs[n]=3 end
  end
  if type(ctors.gunsmithprogressionbuttonhint)=='function' then
   ctors.operatorexecutionbutton=ctors.gunsmithprogressionbuttonhint
   refs.operatorexecutionbutton=3
   refs.gunsmithprogressionbuttonhint=3
  end
  return type(ctors.mpmainmenu)=='function'
 end

 -- iOS pc_entry.lua:24-35 的桌面分支；只包同步构造/切页调用，finally 等价地无论成败恢复。
 local function desktop(fn)
  local C=rawget(G,'CONDITIONS')
  local L=rawget(G,'LUI')
  if type(C)~='table' or type(L)~='table' then return pcall(fn) end
  local m,p,ml,nm,lb=C.IsMobileOrMobileSim,C.IsPC,C.IsUsingMobileLayout,C.IsNewPrivateMatchUIEnabled,C.IsLobbyButtonEnabled
  C.IsMobileOrMobileSim=function() return false end
  C.IsPC=function() return true end
  C.IsUsingMobileLayout=function() return false end
  C.IsNewPrivateMatchUIEnabled=function() return true end
  C.IsLobbyButtonEnabled=function() return true end
  local ok,r=pcall(fn)
  C.IsMobileOrMobileSim,C.IsPC,C.IsUsingMobileLayout,C.IsNewPrivateMatchUIEnabled,C.IsLobbyButtonEnabled=m,p,ml,nm,lb
  return ok,r
 end

 -- 原生 PC 配装页在点击时才读取平台条件并构造子页，因此桌面作用域要覆盖整个页面生命周期。
 local conditionKeys={'IsMobileOrMobileSim','IsPC','IsUsingMobileLayout','IsNewPrivateMatchUIEnabled','IsLobbyButtonEnabled'}
 local function enterDesktopScope()
  local C=rawget(G,'CONDITIONS');local L=rawget(G,'LUI')
  if type(C)~='table' or type(L)~='table' then return false end
  if not M.scopeSaved then
   M.scopeSaved={}
   for _,k in ipairs(conditionKeys) do M.scopeSaved[k]=C[k] end
  end
  C.IsMobileOrMobileSim=function() return false end
  C.IsPC=function() return true end
  C.IsUsingMobileLayout=function() return false end
  C.IsNewPrivateMatchUIEnabled=function() return true end
  C.IsLobbyButtonEnabled=function() return true end
  return true
 end
 local function leaveDesktopScope()
  local s=M.scopeSaved;local C=rawget(G,'CONDITIONS')
  if s and type(C)=='table' then
   -- 原来不存在的键在快照中是 nil，pairs 无法将它们还原。
   for _,k in ipairs(conditionKeys) do C[k]=s[k] end
  end
  if M.scopeGunsmithCondition then
   C.IsGLGunsmithEnabled=M.scopeGunsmithCondition
   M.scopeGunsmithCondition=nil
  end
  M.scopeSaved=nil
 end

 local function setMutable(t,k,v) if type(t)=='table' then t[k]=v end end
 local function saveTabData()
  local T=rawget(G,'MAINMENUTABS')
  local td=T and type(T.TabData)=='table' and T.TabData.PlayMenu or nil
  local store=T and type(T.TabData)=='table' and T.TabData.MPStoreMenu or nil
  if not td then return nil end
  local save=M.tdSaved
  if not save then
   save={menuName=td.menuName,isHidden=td.isHidden,isDisabled=td.isDisabled,
         onFocusCallback=td.onFocusCallback,menuSpecificCallback=td.menuSpecificCallback,
         storeHidden=store and store.isHidden}
   M.tdSaved=save
  end
  return td,store,save
 end
 local function applyTabData()
  local td,store=saveTabData()
  if not td then return end
  td.menuName='PlayMenu'
  setMutable(td,'isHidden',function() return false end)
  setMutable(td,'isDisabled',function() return false end)
  setMutable(td,'onFocusCallback',nil)
  setMutable(td,'menuSpecificCallback',nil)
  -- 商店要在线登录；离线保持隐藏，四个可用 tab 与原生默认一致（runtime：强制显示会卡在登录）。
  if store then setMutable(store,'isHidden',function() return true end) end
 end
 local function restoreTabData()
  local T=rawget(G,'MAINMENUTABS'); local td=T and type(T.TabData)=='table' and T.TabData.PlayMenu or nil
  local store=T and type(T.TabData)=='table' and T.TabData.MPStoreMenu or nil
  local s=M.tdSaved
  if td and s then
   td.menuName=s.menuName
   setMutable(td,'isHidden',s.isHidden)
   setMutable(td,'isDisabled',s.isDisabled)
   setMutable(td,'onFocusCallback',s.onFocusCallback)
   setMutable(td,'menuSpecificCallback',s.menuSpecificCallback)
  end
  if store and s then setMutable(store,'isHidden',s.storeHidden) end
  M.tdSaved=nil
 end

 -- static: 0685 p1/27 在 PopulateRows 前填写 _modifiedMenuData；1058 p135 和
 -- 0415 p20/25/26 让同一组数据驱动原生网格、焦点、主标题和 PlayMenuPlaylistButton。
 local homeCards={
  {'start','开始比赛','', 'mp_mgl_hardhat'},
  {'map','地图与模式','选择地图、玩法和人机','mp_mgl_rust'},
  {'advanced','高级选项','调整画质、性能和操作','mp_mgl_hardhat'},
  {'lan','局域网','创建或加入房间','mp_mgl_verdansk'},
 }
 local function displayName(list,ref)
  if list then for _,v in ipairs(list) do if v.ref==ref then return v.name end end end
 end
 local function homeSelection(lab)
  local ref=lab.selectedMap
  local br=displayName(lab.brMaps,ref)
  local map=br or displayName(rawget(G,'ProjectWZMMPMaps'),ref)
  if not map then return '选择地图与模式',nil end
  local mode=br and (lab.brZombie and '僵尸重生' or '大逃杀') or displayName(rawget(G,'ProjectWZMMPModes'),lab.mpMode)
  return mode and (map..'  ·  '..mode) or map,ref
 end
 local function homeArt(ref,default)
  local image=Lab.mapImage(ref)
  if image~='' then return image end
  return default
 end
 local function prepareHome(play,P)
  local lab=rawget(G,'ProjectWZMLocalCustomization')
  local caption,map=homeSelection(lab)
  local list=play._modifiedMenuData
  local cards={}
  -- static: 1058 p243 @2083..2119、0411 p14。playlistRef 仅供原生标题与背景查表；
  -- 本地动作与文字独立，禁止引用或修改 PrivateMatchButtonList 的在线回调和共享 buttonData。
  local template=P.PrivateMatchButtonList[1]
  for i,spec in ipairs(homeCards) do
   local key,title,desc,ref=spec[1],spec[2],spec[3],spec[4]
   if i==1 then desc=caption;ref=map or ref end
   local image=homeArt(ref,template.buttonData.image)
   cards[i]={id='WzmHome_'..key,homeAction=key,markLocalized=true,ignoreDiscCheck=true,
    playlistRef=template.playlistRef,playlistName=title,playlistDesc=desc,playlistMode=desc,
    buttonData={header=title,subHeader=desc,image=image}}
  end
  local label=list[1] and list[1].rowName or 'LUA_MENU/PRIVATE_MATCH_CAPS'
  play._modifiedMenuData={isGameMenu=true,{rowName=label,isPredefinedRow=true,rowData=cards}}
  play._currentRowIndex=1
  play._scopedData.currentRowIndex=1
  play._scopedData.currentButtonIndex=M.homeIndex or 1
  play.__labHome={map=lab.selectedMap,mode=lab.mpMode,zombie=lab.brZombie,art=template.buttonData.image,
                  brMaps=lab.brMaps,mpCount=#(rawget(G,'ProjectWZMMPMaps') or {})}
 end
 local function buildDesktopHome(fn,preload)
  local P,populate
  local function populateHome(play,controller)
   if play.id~='PlayMenu' then return populate(play,controller) end
   prepareHome(play,P)
   -- 1058 p105 的卡片宽 424 设计单位。仅在生成这一行时为四张卡及左右安全区留出宽度。
   local unit=rawget(G,'_1080p')
   local left,_,right=LUI.primaryRoot:getRect()
   if left and right and right>left then rawset(G,'_1080p',math.min(unit,(right-left)/1920)) end
   local result=populate(play,controller)
   rawset(G,'_1080p',unit)
   return result
  end
  local ok,result=desktop(function()
   -- 首次进入时 playmenu 的 LoadFile 才可能注册共享表，且构造器必须在 PC 条件下加载。
   if preload and not holdRefs() then error('MPMainMenu constructor missing') end
   P=rawget(G,'PLAY_MENU')
   if P then
    populate=P.PopulateRows
    P.PopulateRows=populateHome
   end
   return fn()
  end)
  if P then P.PopulateRows=populate end
  return ok,result
 end

 local function findId(w,id,d)
  if not w or d>10 then return nil end
  local ok,v=pcall(nodeId,w)
  if ok and v==id then return w end
  local okc,c=pcall(nodeFirst,w)
  local n=0
  while okc and c and n<250 do
   local r=findId(c,id,d+1)
   if r then return r end
   n=n+1
   local okn,nx=pcall(nodeNext,c)
   if not okn then break end
   c=nx
  end
  return nil
 end

 local function ensureVisible()
  local root=M.root
  if type(root)~='userdata' then return end
  local mmt=root.MainMenuTabs
  local tm=mmt and mmt.Tabs
  local active=mmt and mmt.activeTabWidget
  if active then
   local ok,vis=pcall(nodeVisible,active)
   if ok and not vis then pcall(nodeShow,active) end
  end
  M.tabManager=tm
 end

 -- 原生 MW22 页面用全局 _1080p 计算尺寸（runtime: 本机默认 2/3，不是 1）。
 -- 在构造前按倍率放大这个设计基准，字体/点击区/布局一起等比放大；root.SetScale 是绝对缩放，
 -- 会把已有默认变换覆盖成数倍裁切（真机已证），这里绝不调用它。
 local function applyDesignScale()
  local base=M.base1080
  if type(base)~='number' then base=rawget(G,'_1080p'); M.base1080=base end
  if type(base)~='number' or base<=0 then return end
  local mult=tonumber(M.scale) or 1
  if mult<0.9 then mult=0.9 elseif mult>1.6 then mult=1.6 end
  rawset(G,'_1080p',base*mult)
 end
 local function restoreDesignScale()
  local base=M.base1080
  if type(base)=='number' and base>0 then rawset(G,'_1080p',base) end
 end

 -- runtime(6058fbe3)：SetScale 是增量变换。缓存的页面会再次入栈，每个原生控件只能校准一次。
 local tuned=setmetatable({},{__mode='k'})
 local function placeLoadoutHeader(outer)
  local _,screenTop=LUI.primaryRoot:getRect()
  local _,top,_,bottom=outer:getRect()
  if not top or not screenTop or top>=screenTop-0.5 or bottom<=top then return end
  local p=outer:GetAnchorsAndPosition()
  -- runtime: MenuTitle has a fixed local height and inherits the overview's scale.
  local dy=(screenTop-top)*(p.bottom-p.top)/(bottom-top)
  outer:SetTop(p.top+dy)
  outer:SetBottom(p.bottom+dy)
 end
 local function moveHeaderTitle(title)
  local p=title:GetAnchorsAndPosition()
  -- SetScale expands from the text element's center. Preserve its left edge beside Back.
  local dx=(p.right-p.left)*0.17
  title:SetLeft(p.left+dx)
  title:SetRight(p.right+dx)
 end

 local function moveBelowHeader(panel,extra)
  local p=panel:GetAnchorsAndPosition()
  panel:SetTop(p.top+extra)
  panel:SetBottom(p.bottom+extra)
 end

 local function tuneHeader(root,loadout)
  local mmt=root.MainMenuTabs or root
  local outer,tabs=mmt.MenuTitle or root.MenuTitle,mmt.Tabs
  if type(tabs)=='userdata' and not tuned[tabs] then
   tabs:setPriority(1900)
   -- 页签已按构造期 _1080p 布局，不要对整排字形和命中区再做一次合成放大。
   tuned[tabs]=true
  end
  if type(outer)~='userdata' or tuned[outer] then return end
  outer:setPriority(1800)
  if root.id=='LoadoutOverview' or (M.loadoutView==root and root.LoadoutSelectButtons) then
   outer:SetupBackButton(0)
   outer:SetVisible(true)
   outer:SetAlpha(1)
   if outer.TitleBacker then outer.TitleBacker:SetVisible(true) end
  end
  if outer.MenuTitle then
   outer.MenuTitle:SetScale(0.34)
   if loadout then moveHeaderTitle(outer.MenuTitle) end
  end
  if outer.BackButtonArrow then outer.BackButtonArrow:SetScale(0.32) end
  local gp=outer.GlobalPlayerInfo
  if type(gp)=='userdata' then
   gp:SetScale(0.30)
   if gp.Border then gp.Border:SetVisible(false) end
   local ok,a=pcall(function() return gp:GetAnchorsAndPosition() end)
   if ok and type(a)=='table' and type(a.left)=='number' and type(a.right)=='number' then
    -- 右侧留白按构造时的设计单位换算，避免固定像素偏移随倍率漂移。
    local dx=math.min(125,155*(M.base1080 or 2/3)*M.scale)
    gp:SetLeft(a.left+dx); gp:SetRight(a.right+dx)
   end
  end
  tuned[outer]=true
 end

 local leaveNativeScope
 local focusTab
 local openPrivateLobby
 local openGameSettings,openAdvanced
 local function bindPress(w,fn)
  if type(w)~='userdata' then return false end
  local h=function(_,ev) return fn(ev) == true end
  local ok=pcall(function()
   w:registerEventHandler('button_action',h)
   w:registerEventHandler('button_action_disable',h)
  end)
  return ok
 end

 -- 只调游戏接口与数据源节点，保留 WZM 两侧干员快照；不重建菜单。
 local function equipOperator(info)
  if type(info)~='table' or type(info.ref)~='string' then return false end
  local O=rawget(G,'OPERATOR');local PD=rawget(G,'PLAYER_DATA')
  if type(O)~='table' or type(PD)~='table' then return false end
  local side=tonumber(info.superfaction) or 0
  local all={3,4,6,7};local wz={6,7}
  local other={}
  for _,g in ipairs(wz) do
   pcall(function()
    local c=PD.IO(0,g).customizationSetup
    other[g]={c.operators[0]:get(),c.operators[1]:get()}
   end)
  end
  local keep={}
  for _,g in ipairs(all) do
   pcall(function() keep[g]=PD.IO(0,g).customizationSetup.operators[1-side]:get() end)
  end
  local ok,err=pcall(O.SetEquippedOperatorRef,0,side,info.ref)
  for _,g in ipairs(all) do
   pcall(function()
    local c=PD.IO(0,g).customizationSetup
    local cur=c.operators[side]
    if cur:get()~=info.ref then cur:set(info.ref) end
    local k,m=keep[g],c.operators[1-side]
    if type(k)=='string' and k~='' and m:get()~=k then m:set(k) end
   end)
  end
  for g,v in pairs(other) do
   pcall(function()
    local c=PD.IO(0,g).customizationSetup
    for s2=0,1 do
     if type(v[s2+1])=='string' and v[s2+1]~='' and c.operators[s2]:get()~=v[s2+1] then c.operators[s2]:set(v[s2+1]) end
    end
   end)
  end
  M.lastEquip=tostring(info.ref)..':'..tostring(ok)..(ok and '' or (':'..tostring(err)))
  log('equip:'..M.lastEquip)
  return ok and true or false
 end

 local function wireSystemButtons(root)
  if type(root)~='userdata' then return end
  if not M.wiredSys then M.wiredSys=setmetatable({},{__mode='k'}) end
  local title=(root.MainMenuTabs or root).MenuTitle or root.MenuTitle
  local info=root.GlobalPlayerInfo or (title and title.GlobalPlayerInfo)
  local function bind(id,kind)
   local w=info and info[id] or findId(info or root,id,0)
   if type(w)~='userdata' or M.wiredSys[w] then return end
   local handlers=w.m_eventHandlers
   local original=handlers and handlers.button_action
   local ok=bindPress(w,function(ev)
    local owner=M.loadoutOpen and M.loadoutView or M.pageView or M.root
    if M.state~='active' or owner~=root or root.__labPageLayer or M.pendingHome then return false end
    local tabs=root.MainMenuTabs and root.MainMenuTabs.Tabs
    if tabs and tabs.__labTabRoute and tabs.__labTabRoute.pending then return false end
    if kind=='settings' and M.pageView==root and tonumber(Lobby.GetCurrentNumLobbyMembers(0))~=1 then
     if ev and ev.name=='button_action' and original then return original(w,ev)==true end
     return false
    end
    M.lastSystem=tostring(kind)..':'..tostring(ev and ev.name)
    M.pendingSystem=kind
    return true
   end)
   if ok then M.wiredSys[w]=true end
  end
  -- 原生主菜单右上：Options=齿轮，PanelPrompt=其左侧按钮；另一枚 Prompt 不篡改。
  bind('Options','settings')
  bind('PanelPrompt','advanced')
  local back=title and title.BackButtonArrow
  if root==M.root and back and not M.wiredSys[back] then
   -- 首页没有上一级离线菜单；其余主标签返回同一个 PlayMenu，子页仍由各自的 FlowManager 处理。
   back:registerEventHandler('button_action',function(_,ev)
    if M.root~=root or M.page or M.loadoutOpen or root.__labPageLayer then return false end
    local tm=root.MainMenuTabs.Tabs
    if tm and tm.__labTabRoute then return tm.__labTabRoute.request(0,ev and ev.controller,ev and ev.focusType,'back') end
    return false
   end)
   M.wiredSys[back]=true
  end
 end

 local function wireLoadout(root)
  if type(root)~='userdata' or M.tabIndex~=1 then return 0 end
  local active=root.MainMenuTabs.activeTabWidget
  if not active then return 0 end
  if M.loadoutTab==active and M.loadoutButton and M.ticks%5~=0 then return 0 end
  local w=active.EditLoadoutButton or findId(active,'EditLoadoutButton',0)
  if M.loadoutTab==active and M.loadoutButton==w then return 0 end
  M.loadoutTab=active
  M.loadoutButton=nil;M.loadoutHandler=nil;M.pendingLoadout=nil
  if type(w)~='userdata' then return 0 end
  local hh=w.m_eventHandlers
  local orig=type(hh)=='table' and hh.button_action or nil
  if w.__labEditAction then orig=w.__labEditAction end
  if type(orig)~='function' then return 0 end
  local ok=bindPress(w,function(ev)
   if M.loadoutButton~=w or M.tabIndex~=1 then return false end
   M.lastLoadoutTouch=tostring(ev and ev.name)
   M.pendingLoadout=true
   return true
  end)
  if ok then
   w.__labEditAction=orig
   M.loadoutButton=w;M.loadoutHandler=orig
   return 1
  end
  return 0
 end

 local function wireOperators(root)
  if type(root)~='userdata' or M.tabIndex~=2 then return 0 end
  local mmt=root.MainMenuTabs
  local a=mmt and mmt.activeTabWidget
  if type(a)~='userdata' then return 0 end
  if M.operatorTab~=a then
   M.operatorTab=a;M.wiredOps={};M.wiredOpsCount=0
  end
  if (M.wiredOpsCount or 0)>=42 then return 0 end
  local got=0
  local q={a};local head=1
  while head<=#q and head<=3200 do
   local w=q[head];head=head+1
   local okid,id=pcall(nodeId,w)
   if type(id)=='string' and id:find('ButtonOperatorSelect',1,true) then
    local oki,info=pcall(nodeInfo,w)
    if oki and type(info)=='table' and type(info.ref)=='string' and not M.wiredOps[w] then
     local ok=bindPress(w,function(ev)
      local info=nodeInfo(w)
      if M.tabIndex~=2 or mmt.activeTabWidget~=a or type(info)~='table' or type(info.ref)~='string' then return false end
      M.lastOperatorTouch=tostring(info.ref)..':'..tostring(ev and ev.name)
      M.pendingEquip={ref=info.ref,superfaction=info.superfaction,codeName=info.codeName,defaultSkin=info.defaultSkin}
      return true
     end)
     if ok then M.wiredOps[w]=true got=got+1 end
    end
   end
   local okc,c=pcall(nodeFirst,w)
   local k=0
   while okc and c and k<160 do
    q[#q+1]=c;k=k+1
    local okn,nx=pcall(nodeNext,c)
    if not okn then break end
    c=nx
   end
  end
  return got
 end

 -- On the offline page, disabled native buttons can still receive pointer events.
 -- The stock button_action starts the engine's private-match flow, so keep it for other rosters only.
 local function wirePrivateControl(root,w,action,tab)
  if type(w)~='userdata' or M.wiredPrivateButtons[w] then return end
  local press
  local function bind(name,handler)
   local old=w.m_eventHandlers and w.m_eventHandlers[name]
   w:registerEventHandler(name,function(self,ev)
    if M.pageView~=root or root.__labPageLayer then press=nil return false end
    if tonumber(Lobby.GetCurrentNumLobbyMembers(0))~=1 then
     press=nil
     if old then return old(self,ev) end
     return false
    end
    return handler(ev)
   end)
  end
  local function fire(ev)
   M.lastPrivateTouch=action..':'..tostring(ev.name)
   if tab then M.pendingChoice=tab else M.pendingPrivateAction=action end
   return true
  end
  local function bindPointer(kind,begin,move,finish)
   local function moved(ev)
    if ev.inside==false then return true end
    if press.x and press.y and ev.x and ev.y then
     return (ev.x-press.x)^2+(ev.y-press.y)^2>144
    end
    return false
   end
   bind(begin,function(ev)
    if not press and ev.inside~=false then
     press={kind=kind,id=ev.id,x=ev.x,y=ev.y}
     return true
    end
    return false
   end)
   bind(move,function(ev)
    if not press or press.kind~=kind or press.id~=ev.id then return false end
    press.drag=press.drag or moved(ev)
    return true
   end)
   bind(finish,function(ev)
    if not press or press.kind~=kind or press.id~=ev.id then return false end
    local valid=not press.drag and not moved(ev)
    press=nil
    return not valid or fire(ev)
   end)
  end
  bindPointer('touch','touchbegin','touchmove','touchend')
  bindPointer('mouse','mousedown','mousemove','mouseup')
  bind('touchcancel',function(ev)
   if press and press.kind=='touch' and (ev.id==nil or press.id==ev.id) then press=nil end
   return true
  end)
  bind('button_action',fire)
  bind('button_action_disable',fire)
  w:SetHandleTouchInput(true)
  w:SetHandleMouse(true)
  M.wiredPrivateButtons[w]=true
 end

 -- static: shared/core 1131 p2 @50..66 保存 _tabElements[index+1]。p30..35 的肩键、
 -- 摇杆和鼠标导航都从当前实例取 FocusTab。只接管这两种输入，不改变引擎的 MenuFlow 导航。
 local function makeTabRoute(root,tm,private)
  local route={buttons={},areas={},count=0}
  function route.request(idx,controller,origin,source)
   if M.state~='active' or M.loadoutOpen then return false end
   if private then
    if M.pageView~=root or M.pendingChoice or M.pendingPrivateAction then return false end
   elseif M.root~=root or M.page or M.pendingHome or M.pendingLoadout then return false end
   if root.__labPageLayer or root.MainMenuTabs.Tabs~=tm or M.pendingSystem or idx<0 or idx>=route.count then return false end
   if tm._currentTab==idx then route.pending=nil; return true end
   if route.pending and route.pending.idx==idx then return true end
   route.pending={idx=idx,controller=controller or 0,origin=origin or 0,button=route.buttons[idx+1]}
   if private then
    M.lastPrivateTouch='tab'..idx..':'..source
   else
    M.lastTouch='tab'..idx..':'..source
    M.clicks=(M.clicks or 0)+1
   end
   return true
  end
  local native=tm.FocusTab
  if native then
   tm.FocusTab=function(self,controller,idx,origin,...)
    if origin~=nil and (origin==FocusType.Gamepad or origin==FocusType.MouseOver) then
     return route.request(idx,controller,origin,'native')
    end
    return native(self,controller,idx,origin,...)
   end
  end
  tm.__labTabRoute=route
  return route
 end
 local function bindTab(route,parent,idx)
  local slot=idx+1
  local function selectTab(sender,ev)
   if route.buttons[slot]~=parent or (ev and ev.inside==false) then return false end
   if sender~=parent and route.areas[slot] and route.areas[slot]~=sender then return false end
   return route.request(idx,ev and ev.controller,ev and ev.focusType,tostring(ev and ev.name))
  end
  parent:registerEventHandler('button_action',selectTab)
  parent:registerEventHandler('button_action_disable',selectTab)
  -- runtime: 3.10 的手指释放在 MouseFocus 子控件，父按钮只收到语义动作。保留原生悬停和焦点动画。
  local ok,c=pcall(nodeFirst,parent)
  while ok and c do
   local _,kind=pcall(nodeType,c)
   local _,id=pcall(nodeId,c)
   if id=='MouseFocus' or kind=='MouseButtonArea' then
    c:registerEventHandler('touchend',selectTab)
    c:registerEventHandler('leftmouseup',selectTab)
    c:registerEventHandler('mouseup',selectTab)
   end
   ok,c=pcall(nodeNext,c)
  end
  route.buttons[slot]=parent
  route.areas[slot]=parent.MouseFocus
 end
 local function wireTabs(root,private)
  local mmt=root.MainMenuTabs
  local tm=mmt and mmt.Tabs
  if not tm then return end
  local route=tm.__labTabRoute or makeTabRoute(root,tm,private)
  local elements=tm._tabElements
  local ok,n=pcall(tabCount,tm)
  if not ok or type(n)~='number' then route.pending=nil;return end
  for i=n+1,route.count do route.buttons[i]=nil;route.areas[i]=nil end
  route.count=n
  local wired=0
  for i=1,n do
   local parent=elements and elements[i]
   if type(parent)=='userdata' then
    if route.buttons[i]~=parent or route.areas[i]~=parent.MouseFocus then bindTab(route,parent,i-1) end
    wired=wired+1
   else
    route.buttons[i]=nil;route.areas[i]=nil
   end
  end
  if not private then
   if n>0 and type(tm._currentTab)=='number' and tm._currentTab>=0 then M.tabIndex=tm._currentTab end
   M.tabManager=tm;M.tabRoute=route;M.tabButtons=route.buttons;M.wiredCount=wired
  end
  return route
 end
 local function takeTab(route)
  if not route then return end
  local request=route.pending
  route.pending=nil
  if request and request.button and route.buttons[request.idx+1]==request.button then return request end
 end
 local function cancelCoveredInput(route)
  if route then route.pending=nil end
  M.pendingHome,M.pendingSystem,M.pendingLoadout,M.pendingEquip=nil,nil,nil,nil
  M.pendingPrivate,M.pendingPrivateAction,M.pendingChoice=nil,nil,nil
 end
 local function selectNativeTab(tm,idx,input)
  return LUI.TabManager.FocusTab(tm,input and input.controller or 0,idx,input and input.origin or 0)
 end

 local function wirePrivate(root)
  if type(root)~='userdata' then return end
  local mmt=root.MainMenuTabs
  local tm=mmt and mmt.Tabs
  if type(tm)~='userdata' then return end
  M.privateTm=tm
  wireTabs(root,true)
  M.wiredPrivateButtons=M.wiredPrivateButtons or {}
  local active=mmt.activeTabWidget
  if M.privateControls==active and M.privateAge>3 and M.privateAge%10~=0 then return end
  M.privateControls=active
  local play=active or root
  wirePrivateControl(root,findId(play,'GameSetupButton',0),'settings','map')
  wirePrivateControl(root,findId(play,'ModesButton',0),'mode','basic')
  -- Back 的原 handler 在 Android 私局栈无上页时不出栈，离开请求要延后到输入派发结束。
  local back=findId(root,'BackButtonArrow',0)
  if type(back)=='userdata' and not M.wiredPrivateButtons[back] then
   local ok=bindPress(back,function(ev)
    if M.pageView~=root or root.__labPageLayer then return false end
    M.lastPrivateTouch='back:'..tostring(ev and ev.name)
    M.pendingPrivateAction='back'
    return true
   end)
   if ok then M.wiredPrivateButtons[back]=true end
  end
  -- static: 0718 p10 binds the start action to StartButton.Button.
  local start=findId(play,'StartButton',0)
  if start then
   wirePrivateControl(root,start.Button,'start')
  end
  wireSystemButtons(root)
 end

 local function leavePrivateLobby()
  local L=rawget(G,'LUI')
  pcall(function() return L.FlowManager.RequestLeaveMenuByName('PrivateMatchLobby',0) end)
  -- 引擎在后续帧才完成出栈。只有从当前 MainMenuMobile 的子树重新找到的根才允许恢复。
  M.recovering=true; M.returnWait=0
  M.page=nil; M.pageView=nil; M.privateTm=nil; M.privateControls=nil; M.pendingChoice=nil
  M.pendingPrivateAction=nil; M.pendingSystem=nil
  M.wiredPrivateButtons={}
  M.privateAge=0
  M.resumeRoot=M.root
  M.root,M.menu,M.tabManager,M.tabRoute=nil,nil,nil,nil
  M.pendingHome=nil
  M.tabButtons={}
  -- 开赛请求归返回后的大厅消费；清理私局控件时不能丢掉它。
  M.pendingPrivate=nil; M.pendingEquip=nil
  M.state='recovering'
  log('private-lobby:returned')
  return true
 end

 local function focusPrivateTab(input)
  local idx=input.idx
  if type(M.pageView)~='userdata' then return false end
  local tm=M.privateTm
  if type(tm)~='userdata' then return false end
  applyDesignScale()
  holdRefs()
  local ok,err=desktop(function() return selectNativeTab(tm,idx,input) end)
  restoreDesignScale()
  wireTabs(M.pageView,true)
  local a=M.pageView.MainMenuTabs and M.pageView.MainMenuTabs.activeTabWidget
  if ok and type(a)=='userdata' then pcall(nodeShow,a) end
  M.lastPrivateTab='tab'..tostring(idx)..':'..tostring(ok)..(ok and '' or (':'..tostring(err)))
  log('private-lobby:'..M.lastPrivateTab)
  return ok and true or false
 end

 focusTab=function(idx,input)
  if M.state~='active' or type(M.root)~='userdata' then return false end
  local root=M.root
  local mmt=root.MainMenuTabs
  local tm=mmt and mmt.Tabs
  if not tm then return false end
  idx=math.floor(tonumber(idx) or 0)
  if idx<0 then idx=0 end
  M.switchN=(M.switchN or 0)+1
  M.wiredOps={}
  M.wiredOpsCount=0
  local okBefore,before=pcall(tabCurrent,tm)
  if not okBefore or type(before)~='number' then before=-1 end
  applyDesignScale()
  holdRefs()
  local build=idx==0 and buildDesktopHome or desktop
  local ok,err=build(function() return selectNativeTab(tm,idx,input) end)
  restoreDesignScale()
  local okAfter,after=pcall(tabCurrent,tm)
  if not okAfter or type(after)~='number' then after=-1 end
  if after>=0 then M.tabIndex=after end
  M.lastSwitch='req='..tostring(idx)..',before='..tostring(before)..',after='..tostring(after)..',ok='..tostring(ok)..',ret='..tostring(err)
  if not ok or after~=idx then
   M.lastErr='tab'..tostring(idx)..':'..M.lastSwitch
   log(M.lastErr)
  end
  ensureVisible()
  return ok and after==idx
 end

 local function updateHome(play,row)
  local home=play.__labHome
  local first=row._buttons and row._buttons[1]
  if not home or not first or not row._rowData[1] or row._rowData[1].homeAction~='start' then return end
  if not home.placed then
   -- runtime: round24 的首行底部越过视口。按真实按钮矩形换算父级偏移，保留原生网格和命中区。
   local _,screenTop,_,limit=LUI.primaryRoot:getRect()
   local _,top,_,bottom=first:getRect()
   if top and bottom and bottom>top and limit and limit>screenTop then
    local list=play.CategoryList
    local p=list:GetAnchorsAndPosition()
    local b=first:GetAnchorsAndPosition()
    local overflow=bottom-limit+(limit-screenTop)*0.065
    if overflow>0 and b.bottom>b.top then
     local dy=overflow*(b.bottom-b.top)/(bottom-top)
     list:SetTop(p.top-dy);list:SetBottom(p.bottom-dy)
     play._row1Position=p.top-dy
    end
    if play.NextRowMouseTriggerZone then play.NextRowMouseTriggerZone:SetHandleMouse(false) end
    if play.RowQuickSelect then play.RowQuickSelect:SetVisible(false) end
    if row.Hint then row.Hint:SetHintText({localizedText='本地游戏',isCurrentRow=true}) end
    home.placed=true
   end
  end
  local lab=rawget(G,'ProjectWZMLocalCustomization')
  local mpCount=#rawget(G,'ProjectWZMMPMaps')
  if home.map==lab.selectedMap and home.mode==lab.mpMode and home.zombie==lab.brZombie and
     home.brMaps==lab.brMaps and home.mpCount==mpCount then return end
  local caption,map=homeSelection(lab)
  local data=row._rowData[1]
  local image=homeArt(map or homeCards[1][4],home.art)
  data.playlistDesc=caption;data.playlistMode=caption
  data.buttonData.subHeader=caption;data.buttonData.image=image
  if first.PlaylistMode then first.PlaylistMode:setText(caption) end
  if first.Image then first.Image:setImage(RegisterMaterial(image)) end
  if row._currentButtonIndex==1 then row:UpdateKeyart(data,true) end
  home.brMaps,home.mpCount=lab.brMaps,mpCount
  home.map,home.mode,home.zombie=lab.selectedMap,lab.mpMode,lab.brZombie
 end

 local function showHomeStart(play,match)
  local home=play.__labHome
  if not home.startHint then
   local scale=rawget(G,'_1080p')
   local panel=LUI.UIImage.new()
   panel:SetAnchorsAndPosition(1,1,0.5,0.5,-410*scale,-62*scale,-64*scale,2*scale)
   panel:SetRGBFromInt(0x141b19)
   panel:SetAlpha(0.92)
   panel:SetHandleMouse(false)
   panel:SetHandleTouchInput(false)
   panel:setPriority(120)
   local text=LUI.UIText.new()
   text:SetAnchorsAndPosition(0,1,0,1,0,0,0,0)
   text:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
   text:SetFontSize(28*scale)
   text:SetAlignment(LUI.Alignment.Center)
   text:SetRGBFromInt(0xeaf3e8)
   text:setText('正在准备对局…')
   panel:addElement(text)
   play:addElement(panel)
   home.startHint=panel
  end
  -- 提示随开局状态收起，开局取消后旧提示不能跨到下一局。
  home.startGeneration=match.gen
  home.startHint:SetVisible(true)
 end

 local function consumeHome(top,request)
  local root=M.root
  if M.tabIndex~=0 or root.MainMenuTabs.activeTabWidget~=request.active or root.__labPageLayer then return end
  local rows=request.play._rows
  if not rows or rows[1]~=request.row then return end
  local buttons,data=request.row._buttons,request.row._rowData
  if not buttons or buttons[request.index]~=request.button or not data or data[request.index]~=request.item then return end
  if request.button.index and request.button.index~=request.index then return end
  local action=request.item.homeAction
  if action=='start' then
   local lab=rawget(G,'ProjectWZMLocalCustomization')
   local _,map=homeSelection(lab)
   if map and request.map==map and request.mode==lab.mpMode and request.zombie==lab.brZombie then
    local st=rawget(G,'ProjectWZMMatchStart')
    if not st or st.phase~='idle' or not top.onTop or top.opening or not DataSources.frontEnd.frontend3D.isSceneRenderable:GetValue(0) then return end
    -- boot_match 持有唯一的房主/访客判定和开局状态机。不可在卡片的输入回调中同步改 party。
    local start=rawget(G,'ProjectWZMLanStart')
    if start and start(top.menu) then
     if st.phase~='idle' and not st.started then showHomeStart(request.play,st) end
     return
    end
   end
   action='map'
  end
  local mod=Lab.pageModule()
  if not mod then return end
  if action=='advanced' then
   mod.openSettingsLayer(root)
  else
   mod.openHomeLayer(root,action)
  end
 end

 local function wirePlayRows(root)
  if M.tabIndex~=0 then return 0 end
  local active=root.MainMenuTabs.activeTabWidget
  local play=active and (active._rows and active or findId(active,'PlayMenu',0))
  if not play then return 0 end
  if M.wiredPlayRoot~=play then
   M.wiredPlayRoot=play;M.wiredPlay=setmetatable({},{__mode='k'});M.wiredPlayCount=0
  end
  local home=play.__labHome
  if home and home.startGeneration~=nil then
   local match=rawget(G,'ProjectWZMMatchStart')
   if not match or match.gen~=home.startGeneration or match.phase=='idle' or match.started then
    home.startHint:SetVisible(false)
    home.startGeneration=nil
   end
  end
  local rows,shared=play._rows,play._scopedData
  if type(rows)~='table' then return 0 end
  if home and rows[1] then updateHome(play,rows[1]) end
  local got=0
  for ri,row in ipairs(rows) do
   if row then
    local sc=row._scopedData
    if type(sc)~='table' then
     sc=shared or {currentRowIndex=row._rowIndex or ri,currentButtonIndex=1}
     row._scopedData=sc
    end
    local btns,rd=row._buttons,row._rowData
    if type(btns)=='table' and type(rd)=='table' then
     for slot=1,#rd do
      local bt=btns[slot]
      if type(bt)=='userdata' and not M.wiredPlay[bt] then
       local function handler(_,ev)
        if M.root~=root or M.page or root.__labPageLayer or M.tabIndex~=0 or root.MainMenuTabs.activeTabWidget~=active then return false end
        -- static: 0415 p25 的 SetRefreshChild 会把同一控件交给另一个内容索引。
        local bi=bt.index or slot
        if play._rows[ri]~=row or not row._buttons or row._buttons[bi]~=bt then return false end
        local item=row._rowData and row._rowData[bi]
        if type(item)~='table' then return false end
        local route=M.tabManager and M.tabManager.__labTabRoute
        -- runtime: 3.10 在禁用状态改变时也会派发 button_action_disable，不能据此开始比赛。
        if item.homeAction and ((ev and ev.name=='button_action_disable') or (route and route.pending) or M.pendingHome or M.pendingSystem) then return true end
        local rowSc=row._scopedData
        if type(rowSc)~='table' then rowSc={} row._scopedData=rowSc end
        rowSc.currentRowIndex=row._rowIndex or ri
        rowSc.currentButtonIndex=bi
        row._currentButtonIndex=bi
        if item.homeAction then
         M.homeIndex=bi
         local lab=rawget(G,'ProjectWZMLocalCustomization')
         M.pendingHome={active=active,play=play,row=row,index=bi,button=bt,item=item,
                        map=lab.selectedMap,mode=lab.mpMode,zombie=lab.brZombie}
         M.lastClick='home:'..item.homeAction
         return true
        end
        local ctrl=tonumber(type(ev)=='table' and ev.controller or nil) or tonumber(bt._controllerIndex) or 0
        local ref=item.playlistRef
        if ref=='privatematch' or ref=='mp_private_match' then
         M.lastClick='pm:queued'
         M.pendingPrivate=true
         return true
        end
        local P=rawget(G,'PLAY_MENU')
        local okp,errp=false,nil
        if type(item.buttonAction)=='function' then
         okp,errp=pcall(item.buttonAction,bt,ctrl)
        end
        if not okp and type(P)=='table' and type(P.StandardPlaylistButtonAction)=='function' then
         okp,errp=pcall(P.StandardPlaylistButtonAction,ctrl,bt,row)
        end
        M.lastClick=tostring(ref or item.id or '?')..':'..tostring(okp)..':'..tostring(errp)
        if not okp then log('play:'..M.lastClick) end
        return true
       end
       local ok=pcall(function()
        bt:registerEventHandler('button_action',handler)
        bt:registerEventHandler('button_action_disable',handler)
       end)
       if ok then M.wiredPlay[bt]=true got=got+1 end
      end
     end
    end
   end
  end
  M.wiredPlayCount=(M.wiredPlayCount or 0)+got
  return got
 end

 local function hideMobile(menu)
  if type(menu)~='userdata' then return end
  local L=menu.MobileMainHubLayout
  if type(L)=='userdata' then pcall(nodeHide,L) end
  local w=menu.PleaseWait
  if type(w)=='userdata' then pcall(nodeAlpha0,w) end
  w=menu.MobileEventCountdownPanel
  if type(w)=='userdata' then pcall(nodeAlpha0,w) end
 end
 local function restoreMobile(menu)
  if type(menu)~='userdata' then return end
  local L=menu.MobileMainHubLayout
  if type(L)=='userdata' then pcall(nodeShow,L) end
  local w=menu.PleaseWait
  if type(w)=='userdata' then pcall(nodeAlpha1,w) end
  w=menu.MobileEventCountdownPanel
  if type(w)=='userdata' then pcall(nodeAlpha1,w) end
 end

 local function detach(reason)
  local root=M.root
  if type(root)=='userdata' then
   local okc,c=pcall(function() return root.getParent and root:getParent() end)
   if okc and c~=nil then pcall(function() root:RemoveFromParent() end) end
   pcall(function() if root.closeTree then root:closeTree() end end)
  end
  if leaveNativeScope then leaveNativeScope() end
  M.returnWeaponMenu=nil
  restoreDesignScale()
  restoreMobile(M.menu)
  restoreTabData()
  restoreLoadHook()
  M.page=nil
  M.pageView=nil
  M.pendingPrivate=nil
  M.pendingPrivateStart=nil
  M.resumeRoot=nil
  M.pendingChoice=nil
  M.root,M.menu,M.tabManager,M.tabRoute=nil,nil,nil,nil
  M.pendingHome=nil
  M.tabButtons={}
  M.wiredPlay={}
  M.wiredPlayCount=0
  M.wiredPlayRoot=nil
  M.wiredOps={}
  M.wiredOpsCount=0
  M.state='off'
  log('detach:'..tostring(reason or ''))
 end

 -- WZM 引擎自带的离线 SystemLink 大厅态 + MW22 原生 PrivateMatchLobby 页。
 -- 不调用原生 CreatePrivateMatch 的在线 PlayMode 链（runtime：会进 WZM 在线登录加载层）。
 -- 延后到 Lab.tick 调用，避免在原生按钮 touchend 回调里同步构造/切换整棵菜单。
 openPrivateLobby=function()
  if M.page=='PrivateMatchLobby' and type(M.pageView)=='userdata' then return true end
  local B,ctors,refs=maps()
  local L=rawget(G,'LUI')
  local FG=rawget(G,'FenceGroups')
  if type(B)~='table' or type(ctors)~='table' or type(FG)~='table' or type(L)~='table' then
   M.lastErr='lobby:no-builder'; log(M.lastErr); return false
  end
  -- runtime：PM ctor 第一层依赖若没租住，OpenMenuInfo 会建出空菜单项 → error_popmenu / DEV 11883。
  local deps={'buttonhelperbar','mainmenutabs','menutab','menutitle','fullgameupsell','socialpartywidget',
   'splitscreenprompt','aarflyoutbase','aarflyout','privatematchlobby','privatematchlobbyplaymenu',
   'privatematchlobbybuttons','privatematchlobbybuttonshorizontal','privatematchstartbutton'}
  for _,n in ipairs(deps) do
   if type(ctors[n])~='function' then pcall(B.LoadFile,n) end
   if type(ctors[n])=='function' then refs[n]=3 end
  end
  if type(ctors.privatematchlobby)~='function' then M.lastErr='lobby:no-ctor'; log(M.lastErr); return false end
  local okfm,fm=pcall(L.FlowManager.GetFlowManager,L.primaryRoot)
  if not okfm or type(fm)~='userdata' then M.lastErr='lobby:no-fm'; log(M.lastErr); return false end
  -- 原生自动导航把栈里任何 fenced 项当成截止点；旧的 MPMainMenu 占位项会挡住后面的菜单。
  local st=fm.menuInfoStack or {}
  for _,mi in ipairs(st) do
   if mi.fenceGroup then
    rawset(mi.fenceGroup,'Frame',function(self) self._state=L.FenceGroup.STATE.pass end)
    mi.fenced=false
   end
  end
  for _,k in ipairs({'PrivateMatchLobby','GameSetup','Maps'}) do FG[k]=nil end
  local prevScoped=L.ActiveScoped
  applyDesignScale()
  local ok,err=desktop(function()
   -- static: 0722 p7/p8 attaches the native squad_lobby character builder to CLIENT_CONNECT.
   local res={pcall(function()
    local Lb=rawget(G,'Lobby'); local mode=nil
    if type(Lb)=='table' and type(Lb.GetModesForCategory)=='function' and type(Lb.gameModeCategories)=='table' then
     local okm,m=pcall(Lb.GetModesForCategory,Lb.gameModeCategories.STANDARD)
     if okm and type(m)=='table' then mode=m[1] end
    end
    local data={modeInfo=mode,isTournament=false,streamingSetup=true}
    -- runtime：本包 ClickStream 在 addMenu 后抛 nil index，使原生解锁语句不执行；此时菜单项已成功入栈。
    -- 不能把 pcall 失败直接当入栈失败，必须以 menuInfoStack 里的实际项为准，建完后再解除按钮锁。
    local okReq,reqErr=pcall(L.FlowManager.RequestAddMenu,'PrivateMatchLobby',true,0,false,data,true)
    local mi=nil
    for _,e in ipairs(fm.menuInfoStack or {}) do if e.name=='PrivateMatchLobby' then mi=e end end
    if not mi then error('push failed: '..tostring(reqErr)) end
    M.lobbyPushNote=okReq and '' or tostring(reqErr)
    if mi.fenceGroup then rawset(mi.fenceGroup,'Frame',function(self) self._state=L.FenceGroup.STATE.pass end) mi.fenced=false end
    if mi.scopedData then L.ActiveScoped=mi.scopedData end
    if mi.menu==nil then fm:OpenMenuInfo(mi) end
    return mi.menu
   end)}
   L.ActiveScoped=prevScoped
   if not res[1] then error(res[2]) end
   return res[2]
  end)
  restoreDesignScale()
  if not ok or type(err)~='userdata' then M.lastErr='lobby:stack:'..tostring(err); log(M.lastErr); return false end
  M.page='PrivateMatchLobby'; M.pageView=err; M.lastErr=nil
  M.privateAge=0
  local UI=L.UIRoot
  if type(UI)=='table' and type(UI.IsButtonInputBlocked)=='function' then
   local okq,blocked=pcall(UI.IsButtonInputBlocked,L.primaryRoot)
   if okq and blocked then
    pcall(UI.BlockButtonInput,L.primaryRoot,false,'mw22-lobby')
    M.lobbyUnlocked=true
   end
  end
  if type(M.root)=='userdata' then pcall(function() M.root:SetVisible(false) end) end
  tuneHeader(err)
  log('private-lobby:stack-opened'..(M.lobbyPushNote~='' and ('|request:'..M.lobbyPushNote) or ''))
  return true
 end
 M.openPrivateLobby=openPrivateLobby

 openGameSettings=function()
  local sb=findId(M.menu,'SettingsButton',0)
  if type(sb)~='userdata' then M.lastSettings='settings:no-button';log(M.lastSettings);return false end
  local ok,err=pcall(function()
   return sb:processEvent({name='button_action',target=sb,controller=0})
  end)
  M.lastSettings='settings:'..tostring(ok)..(ok and '' or (':'..tostring(err)))
  log(M.lastSettings)
  return ok and true or false
 end

 openAdvanced=function()
  local fn=rawget(G,'ProjectWZMLabOpenCfg')
  if type(fn)~='function' then M.lastSettings='advanced:no-entry';log(M.lastSettings);return false end
  local ok,res=pcall(fn)
  M.lastSettings='advanced:'..tostring(ok)..':'..tostring(res)
  log(M.lastSettings)
  return ok and res~=false
 end

 local function openPrivateChoice(tab)
  if tonumber(Lobby.GetCurrentNumLobbyMembers(0))~=1 then return false end
  local mod=Lab.pageModule()
  if not mod then return false end
  local opened=mod.openSelectionLayer(M.pageView,tab)
  if opened then log('private-selection:'..tab) end
  return opened
 end

 leaveNativeScope=function()
  M.loadoutView=nil
  M.previewOwner=nil
  M.previewIndex=nil
  M.previewSlot=nil
  M.previewData=nil
  M.gunsmithScene=nil
  if M.scopeGunFocus then
   local gs=rawget(G,'GUNSMITH')
   if gs.FocusGunPart==M.scopeGunFocus then gs.FocusGunPart=M.scopeOrigGunFocus end
   M.scopeGunFocus,M.scopeOrigGunFocus=nil,nil
  end
  if M.restoreLoadoutGroup then
   M.restoreLoadoutGroup()
   M.restoreLoadoutGroup=nil
  end
  if M.scopeMainGetter then
   local f=LUI.FlowManager
   if f.GetMainScopedData==M.scopeMainGetter then f.GetMainScopedData=M.scopeOrigMainGetter end
   M.scopeMainGetter,M.scopeOrigMainGetter=nil,nil
  end
  if M.scopeSaved then
   local GH=rawget(G,'GL_HACK')
   if type(GH)=='table' then GH.GetGunsmithMaxCategories=M.scopeOrigMax end
   M.scopeOrigMax=nil
   local GS=rawget(G,'GUNSMITH')
   if type(GS)=='table' then GS.maxCategories=M.scopeOrigCat end
   M.scopeOrigCat=nil
  end
  leaveDesktopScope()
  restoreDesignScale()
  M.loadoutOpen=false
 end

 local weaponSlots={'PrimaryWeapon','SecondaryWeapon'}
 local function loadoutCardIndex(grid,card)
  local x,y=grid:GetChildPosition(card)
  if x~=nil and y~=nil then return grid:GetContentIndex(x,y) end
 end

 local function setLoadoutCard(card,row,position)
  -- static: 0394 p11 binds the DDL row and its slot to the native LoadoutButton.
  card.index=row.loadoutIndex
  card.playerData=row.loadout
  card.isDefault=false
  local name=LOADOUT.MobileGetCustomLoadoutName(row.loadout,position+1)
  if type(name)=='string' and name~='' and card._loadoutName~=name then
   card:SetHeaderText(name)
   card._loadoutName=name
  end
  return name
 end

 local function wireLoadoutCard(view,grid,card)
  local handlers=card.m_eventHandlers
  local original=handlers and handlers.button_action
  if type(original)~='function' or original==card.__labLoadoutAction then return end
  local activate=function(w,event)
   if M.loadoutView~=view then return original(w,event) end
   local controller=view._controllerIndex or 0
   local position=loadoutCardIndex(grid,w)
   local rows,count=LOADOUT.GetValidLoadouts(controller)
   local row=position and position<count and rows[position]
   if not row then return false end
   local name=setLoadoutCard(w,row,position)
   local result=original(w,event)
   local sc=LUI.FlowManager.GetScopedData(view)
   if sc.menuState==LOADOUT.MENU_STATE.loadoutEdit then
    -- Keep the native transition, then bind the edit scope and strip to the same DDL row.
    sc.selectedLoadoutIndex=row.loadoutIndex
    sc.loadoutIndex=row.loadoutIndex
    view.LoadoutSelectButtons:SetupGridItems(controller,row.loadoutIndex,row.loadout,nil,view)
    if view.MenuTitle and type(name)=='string' and name~='' then view.MenuTitle:SetTitle(name) end
    M.previewOwner=nil
   end
   return result
  end
  card:registerEventHandler('button_action',activate)
  card.__labLoadoutAction=activate
 end

 local function refreshLoadoutCards(view)
  if not view.Loadouts and not view.Loadouts6Cols then return end
  local rows,count=LOADOUT.GetValidLoadouts(view._controllerIndex or 0)
  local function refreshGrid(grid)
   if not grid then return end
   -- runtime: the virtual grid's cards are linked children, without named fields on the grid.
   local card=grid:getFirstChild()
   while card do
    if card._typeName=='LoadoutButton' then
     local i=loadoutCardIndex(grid,card)
     local row=i and i<count and rows[i]
     if row then
      setLoadoutCard(card,row,i)
      wireLoadoutCard(view,grid,card)
     end
    end
    card=card:getNextSibling()
   end
  end
  refreshGrid(view.Loadouts)
  refreshGrid(view.Loadouts6Cols)
 end

 local function gunCardParts(item)
  local weapon=item and item.WeaponButton
  return item and item.GunsmithButton,weapon and weapon.Button
 end

 -- static: pc_loadout.lua also routes touches outside the weapon strip's clip through the overview.
 local function wireGunsmithTouch(view)
  local strip=view.LoadoutSelectButtons
  if not strip then view.__labGunPress=nil;return end
  local sc=LUI.FlowManager.GetScopedData(view)
  local editing=sc.menuState==LOADOUT.MENU_STATE.loadoutEdit
  if strip.__labMouseEditing~=editing then
   strip:SetMouseHandling(editing)
   strip.__labMouseEditing=editing
  end
  local primary,primaryHighlight=gunCardParts(strip.PrimaryWeapon)
  local secondary,secondaryHighlight=gunCardParts(strip.SecondaryWeapon)
  local press=view.__labGunPress
  if press and (not editing or press.strip~=strip or
     not ((press.item==strip.PrimaryWeapon and press.button==primary) or
          (press.item==strip.SecondaryWeapon and press.button==secondary))) then
   view.__labGunPress=nil
  end
  local newStrip=view.__labGunStrip~=strip
  -- Track input widgets separately from the strip so a card refresh keeps its own touch path.
  if not newStrip and not (primary and not primary.__labGunTouch) and
     not (secondary and not secondary.__labGunTouch) and
     not (primaryHighlight and not primaryHighlight.__labCardTouch) and
     not (secondaryHighlight and not secondaryHighlight.__labCardTouch) then return end
  view.__labGunStrip=strip
  local function target(ev)
   local current=view.LoadoutSelectButtons
   if not current or not ev.x or not ev.y or
      LUI.FlowManager.GetScopedData(view).menuState~=LOADOUT.MENU_STATE.loadoutEdit then return end
   for _,slot in ipairs(weaponSlots) do
    local item=current[slot]
    local b=item and item.GunsmithButton
    if b and not b.disabled and b:IsVisible() and b:GetAlpha()>0.5 then
     local l,t,r,d=b:getRect()
     if l and ev.x>=l and ev.x<=r and ev.y>=t and ev.y<=d then return b,item,current end
    end
   end
  end
  local function wire(node,surface)
   if not node or node.__labGunTouch then return end
   local old=node.m_eventHandlers or {}
   local begin,finish,cancel=old.touchbegin,old.touchend,old.touchcancel
   node:SetHandleTouchInput(true)
   node:registerEventHandler('touchbegin',function(w,ev)
    if not view.__labGunPress and M.loadoutView==view then
     local hit,item,current=target(ev)
     if hit and (surface or hit==node) then
      if current._currFocus~=item and item.WeaponButton then
       item.WeaponButton:processEvent({name='button_over',controller=0,controllerIndex=0})
      end
      view.__labGunPress={button=hit,finger=ev.id or 0,item=item,strip=current}
      return true
     end
    end
    if begin then return begin(w,ev) end
    return false
   end)
   node:registerEventHandler('touchcancel',function(w,ev)
    local press=view.__labGunPress
    if press and (ev.id==nil or ev.id==press.finger) then view.__labGunPress=nil;return true end
    if cancel then return cancel(w,ev) end
    return false
   end)
   node:registerEventHandler('touchend',function(w,ev)
    local press=view.__labGunPress
    if press and press.finger==(ev.id or 0) then
     view.__labGunPress=nil
     local current=view.LoadoutSelectButtons
     if current==press.strip and current._currFocus==press.item and M.loadoutView==view and target(ev)==press.button then
      press.button:processEvent({name='button_action',target=press.button,controller=0,controllerIndex=0})
     end
     return true
    end
    if finish then return finish(w,ev) end
    return false
   end)
   node.__labGunTouch=true
  end
  if newStrip then
   wire(view,true)
   -- This sibling has the stock pointer handler when the strip's clip excludes the button.
   local child=view:getFirstChild()
   while child do
    if child.id=='MouseButtonArea' then wire(child,true);break end
    child=child:getNextSibling()
   end
  end
  wire(primary)
  wire(secondary)
  -- The nested highlight should not capture the weapon card's touch.
  if primaryHighlight and not primaryHighlight.__labCardTouch then
   primaryHighlight:SetHandleTouchInput(false)
   primaryHighlight.__labCardTouch=true
  end
  if secondaryHighlight and not secondaryHighlight.__labCardTouch then
   secondaryHighlight:SetHandleTouchInput(false)
   secondaryHighlight.__labCardTouch=true
  end
 end

 -- static: Android 1813 p26 applies the native gunsmith transition and background together.
 local function gunsmithScene(ctor)
  if type(ctor)~='function' then return end
  local _,post=debug.getupvalue(ctor,1)
  if type(post)~='function' then return end
  local _,setup=debug.getupvalue(post,3)
  if type(setup)~='function' then return end
  local info=debug.getinfo(setup,'S')
  if info.source=='@ui/generated/menus/wzm/loadouts/mobilegunsmith.lua' and info.linedefined==406 then
   return setup
  end
 end

 local function useMobileGunFocus(gs,f)
  local original=gs.FocusGunPart
  if type(original)~='function' then return end
  M.scopeOrigGunFocus=original
  M.scopeGunFocus=function(group,...)
   -- 0429 p12 already restores focus before calling the desktop vise camera (0996 p143).
   local source=debug.getinfo(2,'S')
   if source and source.linedefined==326 and
      source.source=='@ui/generated/widgets/frontend/mp/cas/gunsmith/gunsmithbuttongroupbase.lua' then
    local menu=f.GetCurrentMenu(group.GunsmithButton.DetailButton)
    if menu and menu.id=='GunsmithTabsMenu' then return end
   end
   return original(group,...)
  end
  gs.FocusGunPart=M.scopeGunFocus
 end

 -- static：Android frontend_ui/1816 p0 的四参数 BuildViewer；0428 的 _weaponTable。
 -- 使用当前栏位的引擎数据，用户切换卡片时才更新模型，不把配装写回档案。
 local function previewWeapon(view,overview)
  local owner=overview and view or view.activeTabWidget
  if not owner then return end
  local index,slot,data
  if overview then
   local strip=view.LoadoutSelectButtons
   if not strip then return end
   local item=strip._currFocus
   if item and item~=strip.PrimaryWeapon and item~=strip.SecondaryWeapon and M.previewOwner==owner then return end
   local sc=LUI.FlowManager.GetScopedData(view)
   index=sc and (sc.selectedLoadoutIndex or sc.loadoutIndex) or LOADOUT.GetLoadoutIndex(0)
   slot=item and item==strip.SecondaryWeapon and WEAPON.SecondarySlot or WEAPON.PrimarySlot
   if index==nil or slot==nil then return end
   if M.previewOwner==owner and M.previewIndex==index and M.previewSlot==slot then return end
   local row=LOADOUT.GetFrontendLoadoutWithShowcase(0,index,false)
   local setup=row and row.weaponSetups and row.weaponSetups[slot]
   if not setup then return end
   data=WEAPON.GenerateWeaponTable(setup)
  else
   data=owner._weaponTable
   if M.previewOwner==owner and M.previewData==data then return end
  end
  if not data or not data.weapon or WEAPON.IsWeaponNoneValue(data.weapon) then return end
  local preview=MobileItemPreview
  if not preview or not preview.BuildViewer then return end
  local product={type=LOOT.itemTypes.WEAPON,weaponTable=data}
  local options={allowRotation=false,resetRotation=true}
  FrontEndScene.HideAllCharacters()
  if overview then
   WEAPON.SetGunsmithSceneForWeapon(data.weapon)
  elseif M.previewOwner~=owner and M.gunsmithScene then
   M.gunsmithScene(owner)
  end
  if owner.ProductViewArea then
   owner.ProductViewArea:Setup(0,product,options)
  else
   preview.BuildViewer(owner,0,product,options)
  end
  local viewer=owner.ProductViewArea
  if viewer then
   viewer:setPriority(-100)
   viewer:SetHandleTouchInput(false)
  end
  M.previewOwner,M.previewIndex,M.previewSlot,M.previewData=owner,index,slot,data
 end

 local function gunBacker(parent,alpha,la,ra,ta,ba,l,r,t,b)
  local img=LUI.UIImage.new()
  img.id='LabGunsmithBacker'
  img:SetAnchorsAndPosition(la,ra,ta,ba,l,r,t,b)
  img:SetRGBFromInt(0x0b1115)
  img:SetAlpha(alpha)
  img:setPriority(-20)
  img:SetHandleMouse(false)
  img:SetHandleTouchInput(false)
  parent:addElement(img)
 end

 local function tuneGunsmithDetails(gun)
  if not gun or gun.__labDetailsTuned then return end
  local details=gun.GunsmithWeaponDetails
  local stats=details and details.StatsWithDetails
  if not stats then return end
  gun.__labDetailsTuned=true
  -- Follow the native clips and leave the original button state layers above the backers.
  if M.scale>1 then stats:SetScale(1/M.scale-1) end
  gunBacker(stats,.72,0,0,0,0,-5,-48,-2,5)
  if details.ProgressionButton then gunBacker(details.ProgressionButton,.65,0,0,0,0,0,0,0,0) end
  for i=1,GUNSMITH.maxCategories do
   local slot=gun['GLGunsmithButton'..i]
   local button=slot and slot.GunsmithButton
   local detail=button and button.DetailButton
   if detail and detail.Background then
    local p=detail.Background:GetAnchorsAndPosition()
    gunBacker(detail,.70,p.leftAnchor,p.rightAnchor,p.topAnchor,p.bottomAnchor,p.left-19,p.right-1,p.top+1,p.bottom-1)
   end
  end
 end

 local function placeMagazineSlot(gun)
  local i=ATTACHMENT.GetAttachmentCategoryButton('magazine')
  local slot=i and gun['GLGunsmithButton'..i]
  if not slot or slot.__labMagazinePlaced then return end
  local button=slot.GunsmithButton
  local helper=gun.HelperBar
  if not button or not helper then return end
  local _,limit=helper:getRect()
  local _,_,_,bottom=button:getRect()
  local _,top,_,slotBottom=slot:getRect()
  if not (limit and bottom and top and slotBottom) or slotBottom<=top then return end
  local p=slot:GetAnchorsAndPosition()
  if p.bottom<=p.top then return end
  -- runtime: the native magazine hit area crosses the footer at the desktop scale.
  local overflow=bottom-limit+12
  if overflow>0 then
   local dy=overflow*(p.bottom-p.top)/(slotBottom-top)
   slot:SetTop(p.top-dy)
   slot:SetBottom(p.bottom-dy)
  end
  slot.__labMagazinePlaced=true
 end

 local function alignLoadoutTitles(view,gun)
  local panel=view.LoadoutDetailPanel
  if panel and not panel.__labHeaderClear then
   -- The overview preview panel is laid out before the header is moved into the viewport.
   moveBelowHeader(panel,48*(M.scale/1.18))
   panel.__labHeaderClear=true
  end
  local details=gun and gun.GunsmithWeaponDetails
  if not details or details.__labHeaderClear then return end
  -- Keep the upper weapon identity together without moving the stats or attachment hit areas.
  local dy=34*(M.scale/1.18)
  for _,key in ipairs({'ClassBacker','FluffLine','WeaponName','WeaponType','WeaponLevel',
                       'WeaponLevelMax','BaseWeaponName','DecorativeNumbers','ProtunedTag','TacticalBuildLockUp'}) do
   local node=details[key]
   if node then moveBelowHeader(node,dy) end
  end
  details.__labHeaderClear=true
 end

 local function updateLoadout(top)
  local view=top.menu
  if top.opening or type(view)~='userdata' then return end
  if M.loadoutView~=view then
   if M.loadoutView then M.loadoutView.__labGunPress=nil end
   M.loadoutView=view
   M.previewOwner=nil
   tuneHeader(view,true)
   local title=(view.MainMenuTabs or view).MenuTitle or view.MenuTitle
   if title and title.GlobalPlayerInfo then wireSystemButtons(view) end
   if top.name=='LoadoutOverview' then refreshLoadoutCards(view) end
  end
  if M.pendingSystem then
   local kind=M.pendingSystem
   M.pendingSystem=nil
   if kind=='settings' then openGameSettings() else openAdvanced() end
   return
  end
  if top.name=='LoadoutOverview' then
   if view.MenuTitle then placeLoadoutHeader(view.MenuTitle) end
   alignLoadoutTitles(view)
   if M.ticks%5==0 then refreshLoadoutCards(view) end
   wireGunsmithTouch(view)
   previewWeapon(view,true)
  elseif top.name=='GunsmithTabsMenu' then
   local gun=view.activeTabWidget
   alignLoadoutTitles(view,gun)
   tuneGunsmithDetails(gun)
   if gun and gun.HelperBar then placeMagazineSlot(gun) end
   previewWeapon(view,false)
  end
 end

 -- runtime：EditLoadout 的原生桌面分支打开 LoadoutOverview；子页是按点击时平台条件懒构造的，
 -- 所以先预载并续租，再保持桌面作用域直到整条配装栈退出。此前直接按移动端条件点击只会进手游 Hub。
 local function openNativeLoadout()
  if M.loadoutOpen then return true end
  local btn,handler=M.loadoutButton,M.loadoutHandler
  if type(btn)~='userdata' or type(handler)~='function' then M.lastLoadout='open:no-button';log(M.lastLoadout);return false end
  local B,ctors,refs=maps()
  if type(B)~='table' or type(ctors)~='table' or type(refs)~='table' then M.lastLoadout='open:no-builder';return false end
  for _,n in ipairs({'loadoutoverview','loadoutcustomizationbuttons','loadoutbutton','buttonsmall','loadoutoptionspopup','gameoptionbutton','gamesetupbots','itemdetails','attachmentselect','gunsmithtabsmenu','gunsmith','mobilegunsmith','gunsmithcustomize','mobilegunsmithcustomize'}) do
   pcall(B.LoadFile,n)
   if type(ctors[n])=='function' then refs[n]=3 end
  end
  if type(ctors.loadoutoverview)~='function' then M.lastLoadout='open:no-overview';log(M.lastLoadout);return false end
  local GH=rawget(G,'GL_HACK');local GS=rawget(G,'GUNSMITH')
  if type(GH)~='table' or type(GS)~='table' then M.lastLoadout='open:no-gunsmith-api';return false end
  if not enterDesktopScope() then M.lastLoadout='open:no-conditions';return false end
  -- static: 0012 p72 ties ForceRankedLoadouts to the mobile layout. Android's MP
  -- quick-equip uses RankedLoadouts (1247 p10). Keep that group through native edits.
  local loadout=LOADOUT
  local originalGroup=loadout.GetLoadoutStatsGroup
  local mpGroup=CoD.StatsGroup.RankedLoadouts
  local getGroup=function() return mpGroup end
  loadout.GetLoadoutStatsGroup=getGroup
  M.restoreLoadoutGroup=function()
   if loadout.GetLoadoutStatsGroup==getGroup then loadout.GetLoadoutStatsGroup=originalGroup end
  end
  -- static(0991/0996)：桌面 GUNSMITH.maxCategories=11、GetGunsmithMaxCategories()=10；
  -- WZM 的移动常量 12/11 会让 RemoveUnusedButtons 去 close 第 12 个不存在按钮。
  M.scopeOrigMax=GH.GetGunsmithMaxCategories
  GH.GetGunsmithMaxCategories=function() return 10 end
  M.scopeOrigCat=GS.maxCategories
  GS.maxCategories=11
  local A=rawget(G,'ATTACHMENT')
  local C=rawget(G,'CONDITIONS')
  local enabled=C.IsGLGunsmithEnabled
  if type(enabled)=='function' and A and not A.GetAttachmentCategoryButton('receiver') then
   -- static: 0428 p44 writes _usedButtons[receiverIndex]; Android omits this legacy category.
   -- Preserve GL attachment handling outside that one generated function.
   M.scopeGunsmithCondition=enabled
   C.IsGLGunsmithEnabled=function(...)
    local caller=debug.getinfo(2,'S')
    if caller and caller.linedefined==1009 and
       caller.source=='@ui/generated/menus/frontend/mp/cas/loadouts/gunsmith/gunsmithbase.lua' then return false end
    return enabled(...)
   end
  end
  local f=LUI.FlowManager
  local mainScope=f.GetScopedData(M.menu)
  local getMain=f.GetMainScopedData
  if type(mainScope)=='table' and type(getMain)=='function' then
   -- static: FlowManager 0021 p17 looks only for MainLockoutMenu, absent in the offline stack.
   -- Use the live MainMenuMobile scope for the native return callback and its gunscreen cleanup.
   M.scopeOrigMainGetter=getMain
   M.scopeMainGetter=function(...) return getMain(...) or mainScope end
   f.GetMainScopedData=M.scopeMainGetter
  end
  M.gunsmithScene=gunsmithScene(ctors.mobilegunsmith)
  if M.gunsmithScene then useMobileGunFocus(GS,f) else log('gunsmith-scene:missing') end
  applyDesignScale()
  local ok,err=pcall(handler,btn,{name='button_action',target=btn,controller=0})
  local okf,fm=pcall(LUI.FlowManager.GetFlowManager,LUI.primaryRoot)
  local found=false
  if okf and type(fm)=='userdata' then
   for _,mi in ipairs(fm.menuInfoStack or {}) do
    if (mi.name=='LoadoutOverview' or mi.name=='GunsmithTabsMenu' or mi.name=='AttachmentSelect') and type(mi.menu)=='userdata' then found=true end
   end
  end
  if not ok or not found then
   leaveNativeScope()
   M.lastLoadout='open:failed:'..tostring(ok and 'not-on-stack' or err)
   log(M.lastLoadout)
   return false
  end
  M.loadoutOpen=true
  M.lastLoadout='open:LoadoutOverview'
  log(M.lastLoadout)
  return true
 end

 local function attach(top)
  local menu=top and top.menu
  if type(menu)~='userdata' then return false end
  local resume=M.resumeRoot
  M.resumeRoot=nil
  if resume then
   local child=menu:getFirstChild()
   while child do
    if child==resume then
     M.root,M.menu,M.state=child,menu,'active'
     hideMobile(menu)
     child:SetVisible(true)
     wireTabs(child)
     ensureVisible()
     wirePlayRows(child)
     if not M.pendingPrivateStart then child:processEvent({name='restore_focus',controller=0}) end
     log('private-lobby:resume')
     return true
    end
    child=child:getNextSibling()
   end
  end
  installLoadHook()
  applyTabData()
  applyDesignScale()
  local ok,root=buildDesktopHome(function()
   local B=maps()
   return B.BuildRegisteredType('MPMainMenu',{controllerIndex=0})
  end,true)
  -- _1080p 是共享全局：构造完立刻还原，之后只在切/建 MW22 子页的那次调用期间临时提高。
  restoreDesignScale()
  if not ok or type(root)~='userdata' then
   M.state='failed'
   M.lastErr='build:'..tostring(root)
   log(M.lastErr)
   restoreTabData()
   return false
  end
  local added=false
  local okAdd,errAdd=pcall(function()
   root:SetAnchorsAndPosition(0,0,0,0,0,0,0,0)
   pcall(function() root:setPriority(2200) end)
   menu:addElement(root)
   added=true
  end)
  if not added then
   pcall(function() root:closeTree() end)
   M.state='failed'
   M.lastErr='add:'..tostring(errAdd)
   log(M.lastErr)
   restoreTabData()
   return false
  end
  M.root,M.menu=root,menu
  M.pendingHome=nil
  M.state='active'
  M.tabButtons={}
  M.wiredPlay={}
  M.wiredPlayCount=0
  M.wiredOps={}
  M.wiredOpsCount=0
  M.wiredSys=setmetatable({},{__mode='k'})
  M.loadoutTab=nil;M.operatorTab=nil;M.wiredPlayRoot=nil
  M.loadoutButton=nil;M.loadoutHandler=nil;M.pendingLoadout=nil
  M.pendingEquip=nil
  M.pendingSystem=nil
  M.page=nil
  M.pageView=nil
  M.pendingPrivate=nil
  M.tabIndex=tonumber(select(2,pcall(function() return LUI.TabManager.GetCurrentTabIndex(root.MainMenuTabs.Tabs) end))) or 0
  hideMobile(menu)
  -- 只对配装退出时引擎重建的那棵菜单恢复武器页，普通挂载仍回首页。
  local target=M.returnWeaponMenu==menu and 1 or 0
  M.returnWeaponMenu=nil
  if M.tabIndex~=target then focusTab(target) end
  wireTabs(root)
  wireSystemButtons(root)
  tuneHeader(root)
  wireLoadout(root)
  wirePlayRows(root)
  log('attached:'..tostring(M.wiredCount)..' tabs')
  return true
 end

 -- 与 boot_match 的场景就绪条件一致。重建同一拍不能动 party。
 local function consumePrivateStart(top)
  if not top.onTop or top.opening or not DataSources.frontEnd.frontend3D.isSceneRenderable:GetValue(0) then return end
  local request=M.pendingPrivateStart
  M.pendingPrivateStart=nil
  local fn=rawget(G,'ProjectWZMLanStart')
  local st=rawget(G,'ProjectWZMMatchStart')
  local sel=rawget(G,'ProjectWZMLocalCustomization')
  local menu=top.menu
  if type(fn)~='function' or type(st)~='table' or st.phase~='idle' then
   M.lastPrivateStart='start:unavailable'
  elseif tonumber(Lobby.GetCurrentNumLobbyMembers(0))~=1 then
   M.lastPrivateStart='start:roster-changed'
  elseif sel.selectedMap~=request.map or (sel.mpMode or 'war')~=request.mode then
   M.lastPrivateStart='start:selection-changed'
  else
   local ok,res=pcall(fn,menu)
   if ok and st.phase=='hosting' then
    M.lastPrivateStart='start:hosting'
   else
    M.lastPrivateStart='start:failed:'..tostring(res)..':phase='..tostring(st.phase)
   end
  end
  log(M.lastPrivateStart)
 end

 function M.setScale(s)
  s=tonumber(s)
  if not s then return M.scale end
  if s<0.9 then s=0.9 elseif s>1.6 then s=1.6 end
  M.scale=s
  return M.scale
 end
 function M.focusTab(i) return focusTab(i) end
 function M.status()
  local route=M.tabManager and M.tabManager.__labTabRoute
  return 'state='..tostring(M.state)..' tab='..tostring(M.tabIndex)..' pending='..tostring(route and route.pending and route.pending.idx)..
         ' scale='..tostring(M.scale)..' wired='..tostring(M.wiredCount or 0)..' clicks='..tostring(M.clicks or 0)..
         ' page='..tostring(M.page)..' play='..tostring(M.wiredPlayCount or 0)..' ops='..tostring(M.wiredOpsCount or 0)..
         ' equip='..tostring(M.lastEquip)..' sys='..tostring(M.lastSystem)..' actions='..tostring(M.lastSettings)..
         ' ptab='..tostring(M.lastPrivateTab)..' pact='..tostring(M.lastPrivateAction)..' pstart='..tostring(M.lastPrivateStart)..' ptouch='..tostring(M.lastPrivateTouch)..
         ' loadout='..tostring(M.lastLoadout)..' loadoutOpen='..tostring(M.loadoutOpen==true)..
         ' touch='..tostring(M.lastTouch)..' switch='..tostring(M.lastSwitch)..' lastClick='..tostring(M.lastClick)..' err='..tostring(M.lastErr)..
         ' logs='..table.concat(M.logs or {},' | ')
 end
 function M.detach(reason) detach(reason or 'manual') rawset(_G,'__labMw22NativeGate',false) end

 Lab.tick.add('mw22ui',function()
  M.ticks=(M.ticks or 0)+1
  local lab=rawget(G,'ProjectWZMLocalCustomization')
  local want=type(lab)=='table' and lab.uiStyle=='pc'
  if not want then
   M.pendingPrivateStart=nil
   M.resumeRoot=nil
   if M.state=='active' then detach('style-mobile') end
   return nil
  end
  if M.pendingPrivateStart and M.ticks>=M.pendingPrivateStart.expires then
   M.pendingPrivateStart=nil
   M.lastPrivateStart='start:scene-timeout'
   log(M.lastPrivateStart)
  end
  if M.recovering then
   M.returnWait=(M.returnWait or 0)+1
   local LF=LUI.FlowManager
   local okr,fm=pcall(LF.GetFlowManager,LUI.primaryRoot)
   if not okr or type(fm)~='userdata' then return nil end
   local leaving=false
   for _,mi in ipairs(fm.menuInfoStack or {}) do if mi.name=='PrivateMatchLobby' and mi.menu~=nil then leaving=true end end
   if leaving then
    if M.returnWait>=30 and M.pendingPrivateStart then
     M.pendingPrivateStart=nil
     M.lastPrivateStart='start:leave-timeout'
     log(M.lastPrivateStart)
    end
    return nil
   end
   local FG=rawget(G,'FenceGroups')
   for _,mi in ipairs(fm.menuInfoStack or {}) do
    if mi.fenceGroup then rawset(mi.fenceGroup,'Frame',function(self) self._state=LUI.FenceGroup.STATE.pass end) end
    mi.fenced=false
   end
   if type(FG)=='table' then for _,k in ipairs({'MPMainMenu','MainMenuMobile','PrivateMatchLobby'}) do FG[k]=nil end end
   pcall(function() return fm:RefreshStack() end)
   pcall(function() return fm:AutomaticNavigationFrame() end)
   M.recovering=nil
   M.state='idle'
   log('private-lobby:stack-closed')
   return nil
  end
  if M.state=='active' and M.page=='PrivateMatchLobby' and type(M.pageView)=='userdata' then
   -- 原生栈完成导航后 Lab.top 仍可能缓存成已移除的 MainMenuMobile；私局以我们持有的原生菜单为准。
   -- 私局控件挂原生 MouseButtonArea/按钮事件，动作只排队到下一 tick，不在触摸回调里同步切栈。
   M.privateAge=(M.privateAge or 0)+1
   if M.pageView.__labPageLayer then cancelCoveredInput(M.privateTm and M.privateTm.__labTabRoute);return nil end
   wirePrivate(M.pageView)
   if M.pendingSystem then
    local kind=M.pendingSystem
    M.pendingSystem=nil
    if kind=='settings' then
     openPrivateChoice('basic')
    else
     local mod=Lab.pageModule()
     if mod then mod.openSettingsLayer(M.pageView) end
    end
    return nil
   end
   local input=takeTab(M.privateTm and M.privateTm.__labTabRoute)
   if input then focusPrivateTab(input);return nil end
   if M.pendingChoice and not M.pendingPrivateAction then
    local tab=M.pendingChoice
    M.pendingChoice=nil
    openPrivateChoice(tab)
    return nil
   end
   if M.pendingPrivateAction then
    local act=M.pendingPrivateAction
    M.pendingPrivateAction=nil
    if act=='back' then leavePrivateLobby() return nil end
    if act=='start' then
     local fn=rawget(G,'ProjectWZMLanStart')
     local st=rawget(G,'ProjectWZMMatchStart')
     local sel=rawget(G,'ProjectWZMLocalCustomization')
     local okn,members=pcall(function() return Lobby.GetCurrentNumLobbyMembers(0) end)
     local mapOK=false
     if type(sel)=='table' and type(sel.selectedMap)=='string' then
      for _,entry in ipairs(rawget(G,'ProjectWZMMPMaps') or {}) do
       if type(entry)=='table' and entry.ref==sel.selectedMap then mapOK=true break end
      end
     end
     local modeOK=mapOK
     local modeFn=rawget(G,'ProjectWZMModeOK')
     if modeOK and type(modeFn)=='function' then
      local okm,valid=pcall(modeFn,sel.selectedMap,sel.mpMode or 'war')
      modeOK=okm and valid==true
     end
     if type(fn)~='function' then
      M.lastPrivateStart='start:no-entry'
     elseif type(st)~='table' or st.phase~='idle' then
      M.lastPrivateStart='start:busy:'..tostring(type(st)=='table' and st.phase or type(st))
     elseif not okn or tonumber(members)~=1 then
      M.lastPrivateStart='start:not-solo:'..tostring(okn and members)
     elseif type(sel)~='table' or not mapOK then
      M.lastPrivateStart='start:no-map'
     elseif not modeOK then
      M.lastPrivateStart='start:no-mode'
     else
      M.pendingPrivateStart={map=sel.selectedMap,mode=sel.mpMode or 'war',expires=M.ticks+60}
      M.lastPrivateStart='start:leave-private'
     end
     log(M.lastPrivateStart)
     -- 私局沿用上次的 BR 选择时，先让玩家选多人地图。选择完成后仍须手动按开始。
     if M.lastPrivateStart=='start:no-map' or M.lastPrivateStart=='start:no-mode' then
      openPrivateChoice(mapOK and 'basic' or 'map')
      return nil
     end
     if M.pendingPrivateStart then leavePrivateLobby() end
     return nil
    end
   end
   return nil
  end
  local ok,top=Lab.top()
  if not ok or type(top)~='table' then return nil end
  if M.loadoutOpen then
   if top.name=='LoadoutOverview' or top.name=='GunsmithTabsMenu' or top.name=='AttachmentSelect' then
    updateLoadout(top)
    return nil
   end
   M.loadoutView=nil
   if top.opening or type(top.menu)~='userdata' then return nil end
   local fm=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
   for _,mi in ipairs(fm.menuInfoStack or {}) do
    if mi.name=='LoadoutOverview' or mi.name=='GunsmithTabsMenu' or mi.name=='AttachmentSelect' then return nil end
   end
   -- MainMenuMobile 可以被整棵替换。必须先恢复桌面条件，再判断旧菜单引用。
   leaveNativeScope()
   if top.name=='MainMenuMobile' and M.menu~=top.menu and M.tabIndex==1 then
    M.returnWeaponMenu=top.menu
   end
   lab.lastVisibleMenu=nil
   log('loadout:closed')
  end
  if top.name~='MainMenuMobile' then
   if M.state=='active' then cancelCoveredInput(M.tabRoute) end
   return nil
  end
  if type(top.menu)~='userdata' then return nil end
  if M.state=='active' then
   if M.menu~=top.menu then
    -- 引擎销毁了旧菜单：只丢引用，不碰旧 userdata；下一拍在新 menu 上重建。
    M.root,M.menu,M.tabManager,M.tabRoute=nil,nil,nil,nil
    M.pendingHome=nil
    M.page=nil
    M.pageView=nil
    M.tabButtons={}
    M.state='idle'
    return nil
   end
   if M.pendingPrivateStart then
    consumePrivateStart(top)
    return nil
   end
   if M.root.__labPageLayer then cancelCoveredInput(M.tabRoute);return nil end
   hideMobile(top.menu)
   if M.pendingHome then
    local request=M.pendingHome
    M.pendingHome=nil
    consumeHome(top,request)
    return nil
   end
   if (M.ticks%3)==0 then wireSystemButtons(M.root) end
   wireLoadout(M.root)
   if M.pendingLoadout then
    M.pendingLoadout=nil
    openNativeLoadout()
    if M.loadoutOpen then return nil end
   end
   if M.page=='PrivateMatchLobby' then
    -- 引擎原生 Back/离开私局后栈顶回到 MainMenuMobile；恢复被临时隐藏的 MPMainMenu 图层。
    M.page=nil
    M.pageView=nil
    if type(M.root)=='userdata' then pcall(nodeShow,M.root) end
    ensureVisible()
    log('private-lobby:returned')
    return nil
   end
   if M.pendingPrivate then
    M.pendingPrivate=nil
    openPrivateLobby()
    if M.page=='PrivateMatchLobby' then return nil end
   end
   if M.pendingSystem then
    local kind=M.pendingSystem
    M.pendingSystem=nil
    if kind=='settings' then openGameSettings()
    else
     local mod=Lab.pageModule()
     if mod then mod.openSettingsLayer(M.root) end
    end
    return nil
   end
   if M.pendingEquip then
    local info=M.pendingEquip
    M.pendingEquip=nil
    equipOperator(info)
   end
   local input=takeTab(wireTabs(M.root))
   if input then
    focusTab(input.idx,input)
    wireTabs(M.root)
   else
    if (M.ticks%5)==0 then
     local added=wireOperators(M.root)
     M.wiredOpsCount=(M.wiredOpsCount or 0)+added
    end
    if (M.ticks%3)==0 then ensureVisible() end
   end
   wirePlayRows(M.root)
   return nil
  end
  if M.state=='failed' then return nil end
  attach(top)
  return nil
 end)
end
