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
-- 只在模块完成初始化后释放入口参数，失败时仍保留可诊断的页面源码。
-- 选项页 / 本地对局页 / 大厅卡片入口都走这一个，不再各写一份 loadstring。
function Lab.pageModule()
 local m=rawget(_G,'ProjectWZMPageModule')
 if type(m)=='table' then return m end
 local src=rawget(_G,'ProjectWZMPageSource')
 if type(src)~='string' then return nil end
 local f,err=loadstring(src,'@wzm_page.lua')
 if not f then
  rawset(_G,'ProjectWZMPageError',tostring(err):sub(1,240))
  return nil
 end
 local ok,mod=pcall(f)
 if not ok or type(mod)~='table' then return nil end
 rawset(_G,'ProjectWZMPageModule',mod)
 rawset(_G,'ProjectWZMPageSource',nil)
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

-- otherwzm 202612251347 [hudfree]: LUI has a fixed element pool; references to the old HUD's
-- BR children prevent collection when spectating recreates the HUD. Drop only our cached
-- references after the engine closes it, then collect before the next HUD is allocated.
function LabHud.release()
  LabHud.brKidsRoot, LabHud.brKids = nil, nil
  collectgarbage('collect')
end

-- CreateHud 只包一次。只在这一个调用期间把 IsTouchEnabled 当 false，之后原样恢复。
function LabHud.install()
  local lui = rawget(_G, 'LUI')
  local HM = type(lui) == 'table' and lui.HudManager or nil
  if type(HM) ~= 'table' or type(HM.CreateHud) ~= 'function' then return false end
  if not rawget(HM, '_labClose') and type(HM.CloseHud) == 'function' then
    local close = HM.CloseHud
    rawset(HM, '_labClose', close)
    HM.CloseHud = function(self, ...)
      local had = (self ~= nil and (self.hud ~= nil or self.activeHud ~= nil or self.activeHUD ~= nil))
        or LabHud.brKidsRoot ~= nil
      close(self, ...)
      if had then LabHud.release() end
    end
  end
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
