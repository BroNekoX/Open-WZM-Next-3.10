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
