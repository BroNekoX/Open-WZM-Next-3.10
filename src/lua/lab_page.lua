-- ============================================================================
-- WZM 本地对局 —— 原生页骨架（mobilegmsmenu）+ 自定义布局
--  右上：视角    左栏：大逃杀/多人对战/单人训练    右内容：地图/人机/双方人数/玩法
--  左下：完成
-- ============================================================================
local M = {}

local C_PANEL  = 0x161c23
local C_ON     = 0xc7a03a
local C_OFF    = 0x2b343d
local C_TXT    = 0xf2f2f2
local C_TXT_ON = 0x0d0d0d
local C_DIM    = 0x93a0ac
local C_HINT   = 0x6c7883

local BOT_NAMES   = { '新兵', '普通', '老兵', '战神' }
local SQUAD_NAMES = { [2] = '双人', [3] = '三人', [4] = '四人' }
local BR_MAPS     = { { ref = 'mp_mgl_escape4', name = '重生岛', count = 48 },
                      { ref = 'mp_mgl_verdansk', name = '佛丹斯科', count = 96 } }

local YOFF = 72
-- d78：自定义页的字号整体放大 30%。老版 19~26 px 在手机上明显偏小，
-- 尤其是「高级选项」和「本地游戏」里的滑杆/提示文字。
local TS = 1.3

-- 界面缩放：只作用于「本地对局 / 高级选项」这两页，基准仍是 _1080p。
-- 异形屏 / 平板觉得左右被裁就调小（80%~100%），手机保持 100% 与原版逐像素一致。
-- 值存在 local-settings.json 的 uiScale，重启自动恢复。
local UIK = 1
-- 画面不是 16:9 时（平板 16:10 / 4:3），固定 2160×1080 设计坐标会左右出屏。
-- getRect 是实际视口；除以 _1080p 得到 1080p 设计单位。手机（>=16:9）原样，
-- 只有更窄的平板才把 UIK 压到 1 以下；下限 0.6 留出可读性。
local function viewportFit()
  local ok,x1,y1,x2,y2 = pcall(function() return LUI.primaryRoot:getRect() end)
  if not ok or type(x2) ~= 'number' or type(y2) ~= 'number' then return 1 end
  local w,h = x2-x1, y2-y1
  if w <= 0 or h <= 0 or type(_1080p) ~= 'number' or _1080p <= 0 then return 1 end
  if w * 9 >= h * 16 then return 1 end
  local fw,fh = w/(2160*_1080p), h/(1080*_1080p)
  local f = fw < fh and fw or fh
  if f < 0.6 then f = 0.6 elseif f > 1 then f = 1 end
  return f
end
local function pageScale()
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  local g = type(lab) == 'table' and lab.rendererOptions or nil
  -- 自定义缩放存百分比（ui_scale_pct）：白名单允许 50~150，平板可按屏幕自行调大/调小。
  local pct = tonumber(type(g) == 'table' and g.ui_scale_pct)
  local v = pct and (pct / 100) or (tonumber(type(g) == 'table' and g.uiScale) or 1)
  if v < 0.5 then v = 0.5 elseif v > 1.5 then v = 1.5 end
  -- 只在自动适配因子 <1 的平板上限住用户值；手机保留 120%/150% 原功能。
  local fit = viewportFit()
  if fit < 1 and v > fit then v = fit end
  UIK = v
end
local function px(v) return v * _1080p * UIK end

local function mkLabel(parent, v, x, y, w, h, size, color, align)
  local e = LUI.UIText.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
  e:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
  e:SetFontSize(px((size or 24) * TS))
  e:SetAlignment(align or LUI.Alignment.Center)
  if e.SetVerticalAlignment and LUI.Alignment.Middle then e:SetVerticalAlignment(LUI.Alignment.Middle) end
  e:SetRGBFromInt(color or C_TXT)
  e:setText(v)
  parent:addElement(e)
  return e
end

local function mkTile(parent, x, y, w, h, color, alpha)
  local e = LUI.UIImage.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
  e:SetRGBFromInt(color)
  e:SetAlpha(alpha or 1)
  parent:addElement(e)
  return e
end

local function fullscreen()
  local e = LUI.UIElement.new()
  e:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  return e
end

-- 元素自身 visible 位只由本函数写；缓存同一值后稳态同步不再重复打引擎 SetVisible。
-- （boot_gate 对整层 roomUI 的直接 SetVisible 不走这里：那一层没有缓存读取者。）
local function setVisNow(e, on)
  e:SetVisible(on and true or false)
end
local function setVisible(e, on)
  if not e then return end
  local v = on and true or false
  if e.__labVis == v then return end
  if pcall(setVisNow, e, v) then e.__labVis = v end
end

local PC_SELECTED, PC_FOCUS, PC_SELECTED_FOCUS = 0x9aca42, 0xe7efef, 0xc4f56c
local function lpPaintButton(p)
  local color = p.on and (p.pc and PC_SELECTED or C_ON) or C_OFF
  if p.focused then color = p.on and PC_SELECTED_FOCUS or PC_FOCUS end
  p.fill:SetRGBFromInt(color)
  p.text:SetRGBFromInt((p.on or p.focused) and C_TXT_ON or (p.locked and C_HINT or C_TXT))
end
local function lpSelectButton(p, on, blocked)
  if not p then return end
  p.blocked = blocked
  if p.on == on and not (blocked and p.focused) then return end
  if blocked then p.focused = false end
  p.on = on
  pcall(lpPaintButton, p)
end
-- static: shared/core 0877 p23/24/38。UIButton 已将鼠标、手柄的焦点变化转为同一组事件。
-- 只附加变色处理，保留原生焦点链；失焦时按最新选择恢复，不回写选项。
local function lpButtonFocus(e, event)
  local p = e.__labPaint
  local focused = event.name == 'button_over' and not p.blocked
  if p.focused == focused then return end
  p.focused = focused
  if p.paint then p.paint(p) else lpPaintButton(p) end
end
local function lpBindFocus(e, p)
  e.__labPaint = p
  e:addEventHandler('button_over', lpButtonFocus)
  e:addEventHandler('button_up', lpButtonFocus)
  e:addEventHandler('button_disable', lpButtonFocus)
  e:addEventHandler('button_over_disable', lpButtonFocus)
end
local function lpButtonPaint(e, fill, text, locked)
  local p = {fill = fill, text = text, locked = locked, on = false, focused = false}
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  if lab and lab.uiStyle == 'pc' and not locked then
    p.pc = true
    lpBindFocus(e, p)
  end
  return p
end
local function lpSetFillRGB(fill, c)
  fill:SetRGBFromInt(c)
end

local function lpDsGet(ds, path)
  return ds.new(path):GetValue(0)
end
local function lpLobbyMemberCount()
  return tonumber(Lobby.GetCurrentNumLobbyMembers(0)) or 0
end
local function lpLobbyHostTag()
  return tostring(Lobby.GetLobbyHostGamertag(0) or '')
end

local lpMsFn
local function lpNowMs()
  local f = lpMsFn
  if not f then
    local E = rawget(_G, 'Engine')
    if type(E) == 'table' and type(E.GetMilliseconds) == 'function' then
      f = E.GetMilliseconds
      lpMsFn = f
    end
  end
  if f then
    local ok, v = pcall(f)
    v = ok and tonumber(v) or nil
    if v then return v end
  end
  return (tonumber(os.time()) or 0) * 1000
end

-- 一次 pcall 取 id/首子/下一兄弟：旧实现每个节点新建 3 个闭包并 pcall 3 次。
-- 深度/兄弟上限与原遍历一致（findById 6/80）；单字段抛错时仍按旧语义继续。
local function lpNodeId(e) return e.id end
local function lpFirstChild(e) return e:getFirstChild() end
local function lpNextSibling(e) return e:getNextSibling() end
local function lpNodeParts(e)
  return e.id, e:getFirstChild(), e:getNextSibling()
end

local function lpWalkChildren(c, d, id, maxDepth, maxSib)
  if d > maxDepth then return nil end
  local n = 0
  while c and n < maxSib do
    n = n + 1
    local ok, cid, child, sib = pcall(lpNodeParts, c)
    if not ok then
      local okId, v = pcall(lpNodeId, c)
      cid = okId and v or nil
      local okChild, ch = pcall(lpFirstChild, c)
      child = okChild and ch or nil
      local okSib, nx = pcall(lpNextSibling, c)
      sib = okSib and nx or nil
    end
    if cid == id then return c end
    if d < maxDepth and child then
      local r = lpWalkChildren(child, d + 1, id, maxDepth, maxSib)
      if r then return r end
    end
    c = sib
  end
  return nil
end

local function findById(root, id)
  local ok, child = pcall(lpFirstChild, root)
  if not ok or not child then return nil end
  return lpWalkChildren(child, 1, id, 6, 80)
end

-- Native menu construction needs eleven known descendants. Walking the whole engine tree once
-- keeps the per-node JNI/pcall cost to one traversal while retaining the 6-level/80-sibling bounds.
local function findMany(root, ids)
  local want, found, left = {}, {}, 0
  for i = 1, #ids do
    local id = ids[i]
    if not want[id] then want[id] = true left = left + 1 end
  end
  local function walk(c, d)
    local n = 0
    while c and n < 80 do
      n = n + 1
      local ok, cid, child, sib = pcall(lpNodeParts, c)
      if not ok then
        local okId, v = pcall(lpNodeId, c)
        cid = okId and v or nil
        local okChild, ch = pcall(lpFirstChild, c)
        child = okChild and ch or nil
        local okSib, nx = pcall(lpNextSibling, c)
        sib = okSib and nx or nil
      end
      if want[cid] and found[cid] == nil then
        found[cid] = c
        left = left - 1
        if left == 0 then return true end
      end
      if d < 6 and child then
        if walk(child, d + 1) then return true end
      end
      c = sib
    end
    return false
  end
  local ok, child = pcall(lpFirstChild, root)
  if ok and child then walk(child, 1) end
  return found
end

local LP_STRIP_IDS = { 'GameModeCardGrid', 'JoinWithCodeButton', 'MobileGMSSquadSizeGroup',
                       'MobileGMSGameModeDescription', 'ConfirmButton', 'TabsPlaceholder',
                       'GradientRight', 'GridFadeMask', 'MobileGenericHeader' }
local LP_NATIVE_IDS = {}
for i = 1, #LP_STRIP_IDS do LP_NATIVE_IDS[i] = LP_STRIP_IDS[i] end
LP_NATIVE_IDS[#LP_NATIVE_IDS + 1] = 'MenuTitle'
LP_NATIVE_IDS[#LP_NATIVE_IDS + 1] = 'Icon'
local function lpRemoveFromParent(e) e:RemoveFromParent() end
local function lpSetText(e, v) e:setText(v) end
local function lpSetAlpha(e, a) e:SetAlpha(a) end

local function nativeBase(controller, title)
  local ok, nav = pcall(MenuBuilder.BuildRegisteredType, 'mobilegmsmenu', {})
  local menu
  if ok and nav then menu = nav
  else menu = MenuBuilder.BuildRegisteredType('uielement', controller or 0) menu.id = 'LabModeSelect' end
  if ok and nav then
    local found = findMany(menu, LP_NATIVE_IDS)
    for i = 1, #LP_STRIP_IDS do
      local e = found[LP_STRIP_IDS[i]]
      if e then pcall(lpRemoveFromParent, e) end
    end
    local t = found.MenuTitle
    if t then pcall(lpSetText, t, title) end
    local ic = found.Icon
    if ic then pcall(lpSetAlpha, ic, 0) end
  end
  return menu
end

-- A child page keeps its host and the host's scoped menu data alive.
local function mountPage(owner, build)
  if owner.__labPageLayer then return false end
  local page
  local visible = {}
  local function close()
    owner:Wait(0).onComplete = function()
      if owner.__labPageLayer ~= page then return end
      owner.__labPageLayer = nil
      page:closeTree()
      for _, child in ipairs(visible) do child:SetVisible(true) end
      owner:processEvent({name = 'restore_focus', controller = 0})
    end
  end
  page = build(close)
  if not page then return false end
  local child = owner:getFirstChild()
  while child do
    if child:IsVisible() then visible[#visible + 1] = child end
    child = child:getNextSibling()
  end
  page:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  page:setPriority(2450)
  owner:addElement(page)
  owner.__labPageLayer = page
  for _, child in ipairs(visible) do child:SetVisible(false) end
  page:processEvent({name = 'gain_focus', controller = 0})
  return true
end
M.mountPage = mountPage

-- ---------------------------------------------------------------- 本地对局
-- d79：三页布局（基本 / 高级 / 战斗），不再把「大逃杀/多人/训练」当左栏。
--   基本：游戏模式 + 该模式的地图/人数/玩法
--   高级：局内规则（视角、分数、时长、倒计时、重生保护、最后一搏、护甲、雷达）
--   战斗：玩家增益（血量、伤害、射速、移速、弹药、后座）
-- 局域网不再是一种「游戏模式」：主机设置直接复用多人模式的地图/玩法/人机，入口是「局域网」页签。
local GAME_MODES = { { 'br', '大逃杀' }, { 'mp', '多人' } }
-- 第六个页签「下载」：原来独立的「下载管理」菜单（buildDownload）现在是同页子页。
local PAGE_TABS  = { { 'map', '地图' }, { 'basic', '基本' }, { 'adv', '高级' },
                     { 'match', '对局' }, { 'lan', '局域网' }, { 'join', '加入房间' }, { 'download', '下载' } }
-- 'br' 是旧页签：战区的内容现在直接画在「基本」页里（选中战区模式时出现），
-- 旧存档里的 pageTab='br' 在这里归位，不然会被下面的 tabOk 判成非法、跳回地图页。
local TAB_ALIAS  = { combat = 'match', br = 'basic' }
-- 旧版经典地图（2.11.3 转制），ref 取自老外 oldmaps.json。卡片一直显示：
-- 已装的可以直接选，未装的标「未安装」，点卡片跳到本页「下载」页。
-- 注意 mp_shoothouse2_mobile 是 SHOOT HOUSE（射击屋），不是 LUXURY（酒店）——
-- 老外 defaultLua:548-549 的映射表写得很清楚，见 docs/reverse/CLASSIC-MAPS.md。
local EXTRA_MAPS = { { ref = 'mp_mgl_shipment_iw9', name = '货船' },
                     { ref = 'mp_mgl_luxury', name = '酒店' },
                     { ref = 'mp_scrapyard_mobile', name = '废料场' },
                     { ref = 'mp_mgl_favela_alt', name = '像素贫民窟' },
                     { ref = 'mp_mgl_nuketown', name = '核弹小镇' } }
local COMBAT_ROWS = {
  { key = 'god',   title = '无 限 血 量', vals = { 0, 1 },              labels = { '关', '开' } },
  { key = 'dmg',   title = '伤 害 倍 率', vals = { 1, 2, 3, 5 },        labels = { '1x', '2x', '3x', '5x' } },
  { key = 'fire',  title = '射 速',       vals = { 1, 1.5, 2, 3 },      labels = { '1x', '1.5x', '2x', '3x' } },
  { key = 'move',  title = '移 动 速 度', vals = { 1, 1.2, 1.5, 2 },    labels = { '1x', '1.2x', '1.5x', '2x' } },
  { key = 'ammo',  title = '无 限 弹 药', vals = { 0, 1, 2, 3 },        labels = { '关', '备弹', '弹匣', '全部' } },
  { key = 'recoil',title = '无 后 座',    vals = { 0, 1 },              labels = { '关', '开' } },
}
-- 对局子页固定是 2 列 × 4 行：前六项战斗增益后接固定人机与视角。
-- 八张卡都走同一套「标题 + 分段按钮」布局，不再给最后两项画矮条。
local MATCH_ROWS = {}
for i = 1, #COMBAT_ROWS do MATCH_ROWS[i] = COMBAT_ROWS[i] end
MATCH_ROWS[#MATCH_ROWS + 1] = { key = 'freezeBots', ids = { 'fixed_0', 'fixed_1' },
  title = '固 定 人 机', vals = { 0, 1 }, labels = { '关', '开' } }
MATCH_ROWS[#MATCH_ROWS + 1] = { key = 'third', ids = { 'view_1', 'view_2' }, title = '视 角',
  vals = { false, true }, labels = { '第一人称', '第三人称' } }
local function build(controller, privateTab, closeLayer, homeTab)
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  if type(lab) ~= 'table' then return nil end
  pageScale()
  local MP_MAPS  = rawget(_G, 'ProjectWZMMPMaps') or {}
  local MP_MODES = rawget(_G, 'ProjectWZMMPModes') or {}
  if type(privateTab) ~= 'string' then privateTab = nil end

  local menu = nativeBase(controller, '本地对局')

  local paint, panelPaint = {}, nil
  local closePage, selectTab, syncAll
  local function notify(key, on)
    lpSelectButton((panelPaint and panelPaint[key]) or paint[key], on and true or false)
  end

  local function button(parent, key, value, x, y, w, h, fn, size)
    local e = LUI.UIButton.new()
    e.id = key
    e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
    local fill = LUI.UIImage.new()
    fill:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
    fill:SetRGBFromInt(C_OFF)
    e:addElement(fill)
    local fs = (size or 22) * TS
    local t = LUI.UIText.new()
    t:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(-w / 2), px(w / 2), px(-fs * 0.85), px(fs * 0.85))
    t:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
    t:SetFontSize(px(fs))
    t:SetAlignment(LUI.Alignment.Center)
    if t.SetVerticalAlignment and LUI.Alignment.Middle then t:SetVerticalAlignment(LUI.Alignment.Middle) end
    t:SetRGBFromInt(C_TXT)
    t:setText(value)
    e:addElement(t)
    e:registerEventHandler('button_action', function()
      local ok, err = pcall(fn)
      if not ok then
        rawset(_G, 'ProjectWZMPageError', 'menu:' .. tostring(err))
      end
      return true
    end)
    parent:addElement(e)
    local colors = panelPaint or paint
    colors[key] = lpButtonPaint(e, fill, t)
    return e
  end

  local function isMPref(ref)
    for i = 1, #MP_MAPS do if MP_MAPS[i].ref == ref then return true end end
    return false
  end
  local function brInfo(ref)
    for i = 1, #BR_MAPS do if BR_MAPS[i].ref == ref then return BR_MAPS[i] end end
    return nil
  end
  local function modeName(ref)
    for i = 1, #MP_MODES do if MP_MODES[i].ref == ref then return MP_MODES[i].name end end
    return ref
  end
  local function mapName(ref)
    for i = 1, #MP_MAPS do if MP_MAPS[i].ref == ref then return MP_MAPS[i].name end end
    return ref or ''
  end
  -- 局域网：桥在 UI VM 里写 ProjectWZMLanState（页面只读），命令写 ProjectWZMLanCmd。
  local function lanState()
    local s = rawget(_G, 'ProjectWZMLanState')
    if type(s) ~= 'table' then return {} end
    return s
  end
  local function sendLan(op, arg)
    -- 原有 scan/joinip/join 仍走 baseline labLan（它已做完整扫描/加入状态机）。
    -- 新的 lobby_kick 等管理命令走独立通道：baseline 的 split('|') + clean() 会截 200 字，
    -- 且丢不了带 | 的载荷；boot_pump 把它转成 'lanadmin:<seq>|op|arg' 给 JS。
    local nativeOps = (op == 'scan' or op == 'joinip' or op == 'join')
    -- stop-host schedules xstartprivateparty +1s; a join in that window would have its
    -- freshly joined party wiped by the stale timer (join succeeds, then 20s later
    -- “无法连接到主机”). The join intent must cancel that one-shot before any command.
    if op == 'join' or op == 'joinip' then
      -- 重复请求不能触发 SystemLink 初始化，尤其是 roster 尚未恢复的新 VM。
      local now = os.time()
      local st = lanState()
      if st.joinBusy then return end
      local lastJoin = tonumber(lab.lanJoinIssuedAt) or 0
      local alreadyGuest = tonumber(st.lanGuest) == 1 or (tonumber(st.partyActive) == 1 and tonumber(st.partyHost) ~= 1)
      if alreadyGuest or (now - lastJoin >= 0 and now - lastJoin < 3) then
        if type(lab.__lanLog) == 'function' then pcall(lab.__lanLog, 'lan-join', alreadyGuest and 'ignored: already in a party' or 'ignored: join debounce') end
        return
      end
      lab.lanJoinIssuedAt = now
      if rawget(_G, 'ProjectWZMLanRestartPartyAt') then
        rawset(_G, 'ProjectWZMLanRestartPartyAt', nil)
        if type(lab.__lanLog) == 'function' then pcall(lab.__lanLog, 'lan-restart', 'cancelled by join') end
      end
      local ready = rawget(_G, 'ProjectWZMSystemLinkReady')
      if type(ready) == 'function' then pcall(ready) end
      rawset(_G, 'ProjectWZMLanHosting', false)
      lab.lanRoomDismissed = false
      lab.lanRoomJoinAt = now
      lab.lanExitPending = nil
    end
    lab.lanCmdSeq = (tonumber(lab.lanCmdSeq) or 0) + 1
    local a = ''
    if arg ~= nil then a = tostring(arg) end
    local msg = tostring(lab.lanCmdSeq) .. '|' .. op .. '|' .. a
    if nativeOps then
      rawset(_G, 'ProjectWZMLanCmd', msg)
      -- 同一条 join 还要把上一间 host 的 JS 记忆关掉；走已有的 admin 出口，序号沿用同一个。
      if op == 'join' or op == 'joinip' then
        lab.lanJoinSeq = lab.lanCmdSeq
        lab.lanAdminCmd = tostring(lab.lanCmdSeq) .. '|lanhost|0'
      end
    else lab.lanAdminCmd = msg end
    -- 点了加入就回 MainMenu：Lab.lanRoomTick 会立刻盖房间层（lanRoomJoinAt 窗口内
    -- 即使 n=1 也显示“正在加入”），不让玩家再看到会闪的原生大厅。
    if (op == 'join' or op == 'joinip') and type(closePage) == 'function' then privateTab = nil closePage() end
  end
  local function kindName(k)
    if k == 'HOTSPOT' then return '热点' end
    if k == 'WI-FI' then return 'Wi-Fi' end
    if k == 'OFFLINE' then return '离线' end
    if k == nil or k == '' then return '未知' end
    return tostring(k)
  end
  local function validIp(s)
    local a, b, c, d = tostring(s or ''):match('^(%d+)%.(%d+)%.(%d+)%.(%d+)$')
    if not a then return false end
    for _, v in ipairs({ a, b, c, d }) do
      if tonumber(v) > 255 then return false end
    end
    return true
  end
  local function gatewayIp()
    local g = tostring(lanState().gatewayIp or '')
    local p = g:match('^(%d+%.%d+%.%d+)%.%d+$')
    if p then return p .. '.1' end
    return '192.168.1.1'
  end

  local rules = lab.matchRules or {}
  local combat = lab.combat or {}
  local st = {
    tab      = homeTab or privateTab or lab.pageTab,
    game     = privateTab and 'mp' or lab.gameMode or (isMPref(lab.selectedMap) and 'mp' or 'br'),
    map      = lab.selectedMap,
    brZombie = lab.brZombie == true and lab.selectedMap == 'mp_mgl_escape4',
    mpMode   = lab.mpMode,
    squad    = lab.squadSize,
    bots     = lab.botDifficulty or 0,
    third    = lab.thirdPerson and true or false,
    -- 你的阵营：2 = 特别小组（SpecGru / Friendly），1 = 战术核心（KorTac / Enemy）。
    -- 老外 PC 大厅的「你的阵营」就是这一项；默认特别小组。
    side     = tonumber(lab.side) or 2,
    thread   = tonumber(lab.threadOpt) or 0,
    brCount  = (lab.selectedBRCount and lab.selectedBRCount()) or 48,
    friendly = tonumber(lab.friendlyBots) or 5,
    enemy    = tonumber(lab.enemyBots) or 6,
    score    = tonumber(rules.score) or 0,
    minutes  = tonumber(rules.minutes) or 20,
    start    = tonumber(rules.start) or 5,
    spawn    = tonumber(rules.spawn) or 2,
    lastStand= tonumber(rules.lastStand) or 1,
    armor    = tonumber(rules.armor) or 1,
    radar    = tonumber(rules.radar) or 1,
    god      = tonumber(combat.god) or 0,
    dmg      = tonumber(combat.dmg) or 1,
    fire     = tonumber(combat.fire) or 1,
    move     = tonumber(combat.move) or 1,
    ammo     = tonumber(combat.ammo) or 0,
    recoil   = tonumber(combat.recoil) or 0,
    freezeBots = tonumber(combat.freezeBots) or 0,
  }
  if TAB_ALIAS[st.tab] then st.tab = TAB_ALIAS[st.tab] end
  local tabOk = false
  for i = 1, #PAGE_TABS do if PAGE_TABS[i][1] == st.tab then tabOk = true end end
  if not tabOk then st.tab = 'map' end
  -- 旧存档 gameMode='lan' 归到多人：局域网页签只负责开/关主机，不再单独保存游戏模式。
  if st.game ~= 'br' and st.game ~= 'mp' then st.game = isMPref(st.map) and 'mp' or 'br' end
  if st.squad ~= 2 and st.squad ~= 3 and st.squad ~= 4 then st.squad = 2 end
  if st.game == 'br' then
    if not brInfo(st.map) then st.map = BR_MAPS[1].ref end
  else
    if not isMPref(st.map) then st.map = MP_MAPS[1] and MP_MAPS[1].ref or st.map end
  end
  -- 从大逃杀切到多人时 mpMode 还是 'br'：引擎那边 MP 图配 'br' 是非法组合，
  -- 开局会静默失败（点了没反应），所以这里必须归一到第一个 MP 玩法。
  if st.game ~= 'br' and (st.mpMode == nil or st.mpMode == 'br' or st.mpMode == '') then
    st.mpMode = (MP_MODES[1] and MP_MODES[1].ref) or 'war'
  end
  local modeOkInit = rawget(_G, 'ProjectWZMModeOK')
  if st.game ~= 'br' and type(modeOkInit) == 'function' and not modeOkInit(st.map, st.mpMode) then st.mpMode = 'war' end
  st.brCount = tonumber(st.brCount) or 48

  local function clampCounts()
    local ff, ee = tonumber(st.friendly) or 0, tonumber(st.enemy) or 0
    if ff < 0 then ff = 0 elseif ff > 10 then ff = 10 end
    if ee < 0 then ee = 0 elseif ee > 10 then ee = 10 end
    -- 两侧都为 0 是合法选择；不要再悄悄改回 1 个敌人（6.6.0 实测 0/0 能进图）。
    st.friendly, st.enemy = ff, ee
    if st.game == 'br' and lab.brCountForMap then st.brCount = lab.brCountForMap(st.map, st.brCount) end
  end

  -- 每张 BR 图独立保存总人数，未保存的地图使用自己的默认值。
  local function saveBrCount()
    if brInfo(st.map) then
      lab.brCounts = lab.brCounts or {}
      lab.brCounts[st.map] = st.brCount
    end
  end
  local function selectMap(ref)
    if st.map == ref then return end
    saveBrCount()
    st.map = ref
    if brInfo(ref) then
      local n = tonumber(lab.brCounts and lab.brCounts[ref])
      st.brCount = lab.brCountForMap and lab.brCountForMap(ref) or n or (ref == 'mp_mgl_verdansk' and 32 or 48)
    end
  end

  local function commit()
    clampCounts()
    lab.pageTab       = st.tab
    lab.gameMode      = st.game
    lab.selectedMap   = st.map
    -- BR 页的「玩法 / 地图」只写 lab.brMap；地图卡片也只写 st.map。
    -- 这里把 BR 的 st.map 回写 brMap，commit 后两个状态永远同值。
    if st.game == 'br' and brInfo(st.map) then lab.brMap = st.map end
    lab.brZombie = st.game == 'br' and st.map == 'mp_mgl_escape4' and st.brZombie == true
    local modeCheck = rawget(_G, 'ProjectWZMModeOK')
    if st.game ~= 'br' and type(modeCheck) == 'function' and not modeCheck(st.map, st.mpMode) then st.mpMode = 'war' end
    if st.game == 'mp' and (not st.mpMode or st.mpMode == '' or st.mpMode == 'br') then
      st.mpMode = (MP_MODES[1] and MP_MODES[1].ref) or 'war'
    end
    lab.mpMode = st.game == 'br' and 'br' or st.mpMode
    lab.squadSize     = st.squad
    lab.botDifficulty = st.bots
    lab.thirdPerson   = st.third
    lab.side          = (tonumber(st.side) == 1) and 1 or 2
    lab.sideRandom    = nil
    -- 起图前 pinHostTeam 读的就是这个全局：页面选完就发布，免得两条路径各算各的。
    rawset(_G, 'ProjectWZMHostTeam', lab.side)
    -- 阵营要跨重启保留。走已有 gfx 数值存档（GFX 白名单另加 team_side），
    -- 不能只放 lab.side：settingsJson 不序列化它，重启后又会回到默认特别小组。
    if type(lab.rendererOptions) == 'table' then lab.rendererOptions.team_side = lab.side end
    lab.threadOpt     = st.thread
    lab.friendlyBots  = st.friendly
    lab.enemyBots     = st.enemy
    -- 局内规则只有一份真源：lab.matchRules。高级页的规则行（part_match 的 partRulesRows）
    -- 点选时直接写这张表，lab_boot 起图 / 存档也读它；st 只是建页面那一刻的快照。
    -- 以前这里反手拿快照去覆盖 mr，刚点完的值立刻被旧快照盖回去（点了没反应、高亮也不保持），
    -- 所以改成 mr -> st 单向同步：commit 只回读规则，绝不回写，其余规则项也不重建。
    local mr = lab.matchRules
    if type(mr) ~= 'table' then
      -- 页面比 lab_boot 先建时 mr 还不存在：此刻快照才是唯一的值，先落进 mr，之后一律以 mr 为准。
      mr = { score = st.score, minutes = st.minutes, start = st.start, spawn = st.spawn,
             lastStand = st.lastStand, armor = st.armor, radar = st.radar }
      lab.matchRules = mr
    end
    st.score     = tonumber(mr.score)     or st.score
    st.minutes   = tonumber(mr.minutes)   or st.minutes
    st.start     = tonumber(mr.start)     or st.start
    st.spawn     = tonumber(mr.spawn)     or st.spawn
    st.lastStand = tonumber(mr.lastStand) or st.lastStand
    st.armor     = tonumber(mr.armor)     or st.armor
    st.radar     = tonumber(mr.radar)     or st.radar
    lab.combat = {
      god = st.god, dmg = st.dmg, fire = st.fire,
      move = st.move, ammo = st.ammo, recoil = st.recoil,
      freezeBots = st.freezeBots or 0,
    }
    rawset(_G, 'ProjectWZMBRCount', tonumber(st.brCount) or 0)
    rawset(_G, 'ProjectWZMFriendlyBots', st.friendly)
    rawset(_G, 'ProjectWZMEnemyBots', st.enemy)
    saveBrCount()
    if type(lab.setMatchPerspective) == 'function' then pcall(lab.setMatchPerspective, st.third) end
    if type(lab.refreshSelection) == 'function' then pcall(lab.refreshSelection) end
    -- 设置/画质/战斗都走同一个脏标记，由泵序列化后交给桥写 local-settings.json
    lab.pendingSettings = true
  end

  -- 左栏与主卡同高（-445..430），页签从 -431 开始、完成贴底 332..420（按钮高 88）。
  -- 正常排列：与高级选项同一间隙（88 高、步进 95、gap=7），不再为了填满整栏把页签拉开。
  mkTile(menu, -1080, -445, 252, 875, C_PANEL, 0.9)
  local TAB_H, SIDE_TOP, TAB_STEP = 88, -431, 95
  for i, t in ipairs(PAGE_TABS) do
    button(menu, 'ptab_' .. t[1], t[2], -1068, SIDE_TOP + (i - 1) * TAB_STEP, 228, TAB_H,
      function() selectTab(t[1]) end, 24)
  end
  button(menu, 'done', '完成', -1068, 332, 228, 88, function()
    commit() closePage()
  end, 29)

  -- 主卡片
  mkTile(menu, -804, -445, 1884, 875, C_PANEL, 0.9)
  local panels = {}
  panels.map = function(host)
    -- ============================================================ 地图
    -- 这一页只做两件事：选模式（大逃杀 / 多人）、选地图（卡片）。
    -- 卡片按模式分两组，切模式只切显隐，不重建菜单。
    local mapTab = fullscreen()
    host:addElement(mapTab)
    mkLabel(mapTab, '模式', -780, -412, 120, 44, 23, C_DIM, LUI.Alignment.Left)
    for i, g in ipairs(GAME_MODES) do
      button(mapTab, 'game_' .. g[1], g[2], -600 + (i - 1) * 280, -420, 264, 78, function()
        if st.game == 'br' and g[1] ~= 'br' then saveBrCount() end
        st.game = g[1]
        if st.game == 'br' then
          if not brInfo(st.map) then st.brZombie = false selectMap(BR_MAPS[1].ref) end
        else
          st.brZombie = false
          if not isMPref(st.map) then st.map = MP_MAPS[1] and MP_MAPS[1].ref or st.map end
        end
        commit() syncAll()
      end, 24)
    end
    local modeHint = mkLabel(mapTab, '', 260, -414, 760, 44, 20, C_HINT, LUI.Alignment.Right)

    -- Two rows in the right content card: stock maps on row 1, converted maps on row 2. Six 292px cards fit for future maps.
    local CARD_W, CARD_H, CARD_GAP = 292, 300, 10
    local CARD_X0, CARD_Y1, CARD_Y2 = -780, -326, -8
    local CARD_PAL = { 0x1f3a4d, 0x4d3320, 0x2f3d22, 0x3a2a4d, 0x4d2a33, 0x274033 }
    -- 卡片里的元素全部按「卡片中心」的偏移摆（0.5 锚点 + 绝对像素）。
    -- 引擎的 SetAnchorsAndPosition 是 (左锚, 上锚, 右锚, 下锚, 左, 上, 右, 下)，
    -- 非对称锚点 (0,1,0,1) 会被当成同一对边 → 宽 0、高为负的退化矩形：
    -- 图缩到卡片左上角一小块、文字跑到卡片上方，就是之前地图页的现象。
    local CW2, CH2 = -CARD_W / 2, -CARD_H / 2
    local cards = {}
    -- Converted cards are live: installed, runtime-active (after restart) and missing are three distinct states.
    local function extraStatus(ref)
      local installed = type(lab.mapPacks) == 'table' and lab.mapPacks[ref] == true
      local active = false
      local found = rawget(_G, 'ProjectWZMOldMapsFound')
      if type(found) == 'table' then for i = 1, #found do if found[i] == ref then active = true break end end end
      return active, installed
    end
    local function mapCard(container, row, col, ref, name, sub, br, extraRef, pick, cardSuffix)
      local x = CARD_X0 + (col - 1) * (CARD_W + CARD_GAP)
      local yTop = row == 1 and CARD_Y1 or CARD_Y2
      local body = LUI.UIButton.new()
      body.id = 'map_' .. ref .. (cardSuffix and ('_' .. cardSuffix) or '')
      body:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + CARD_W),
        px(yTop + YOFF), px(yTop + CARD_H + YOFF))
      container:addElement(body)
      local bord = LUI.UIImage.new()
      bord:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2), px(CW2 + CARD_W), px(CH2), px(CH2 + CARD_H))
      bord:SetRGBFromInt(C_OFF)
      body:addElement(bord)
      local fill = LUI.UIImage.new()
      fill:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2 + 4), px(CW2 + CARD_W - 4), px(CH2 + 4), px(CH2 + CARD_H - 4))
      fill:SetRGBFromInt(C_PANEL)
      body:addElement(fill)
      -- 展示图先留「色块 + 角标」：引擎地图材质名还没定（不许猜），
      -- 等确认了资源名再叠 SetImage，这里保证没有素材也是完整卡片。
      local shot = LUI.UIImage.new()
      shot:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2 + 8), px(CW2 + CARD_W - 8), px(CH2 + 8), px(CH2 + CARD_H - 100))
      shot:SetRGBFromInt(CARD_PAL[((col - 1) % #CARD_PAL) + 1])
      shot:SetAlpha(0.62)
      body:addElement(shot)
      -- 地图展示图：引擎自己的加载图（老外 PC hub 用的同一个入口）。取不到就只剩色块。
      local pic = LUI.UIImage.new()
      local hasImage = false
      pic:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2 + 8), px(CW2 + CARD_W - 8), px(CH2 + 8), px(CH2 + CARD_H - 100))
      pic:SetAlpha(0)
      body:addElement(pic)
      pcall(function()
        local mp = rawget(_G, 'MP')
        if type(mp) == 'table' and type(mp.GetLobbyMapImage) == 'function' then
          pic:setImage(RegisterMaterial(mp.GetLobbyMapImage(ref)))
          pic:SetAlpha(1)
          hasImage = true
        end
      end)
      local badge = LUI.UIText.new()
      badge:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2 + 18), px(CW2 + CARD_W - 18), px(CH2 + 12), px(CH2 + 46))
      badge:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
      badge:SetFontSize(px(20 * TS))
      badge:SetAlignment(LUI.Alignment.Left)
      if badge.SetVerticalAlignment and LUI.Alignment.Middle then badge:SetVerticalAlignment(LUI.Alignment.Middle) end
      badge:SetRGBFromInt(0xffffff)
      badge:setText(br and '大逃杀' or '多人')
      body:addElement(badge)
      local nm = LUI.UIText.new()
      nm:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2 + 12), px(CW2 + CARD_W - 12), px(CH2 + 210), px(CH2 + 250))
      nm:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
      nm:SetFontSize(px(27 * TS))
      nm:SetAlignment(LUI.Alignment.Left)
      if nm.SetVerticalAlignment and LUI.Alignment.Middle then nm:SetVerticalAlignment(LUI.Alignment.Middle) end
      nm:SetRGBFromInt(C_TXT)
      nm:setText(name)
      body:addElement(nm)
      local sb = LUI.UIText.new()
      sb:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2 + 12), px(CW2 + CARD_W - 12), px(CH2 + 250), px(CH2 + 284))
      sb:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
      sb:SetFontSize(px(18 * TS))
      sb:SetAlignment(LUI.Alignment.Left)
      if sb.SetVerticalAlignment and LUI.Alignment.Middle then sb:SetVerticalAlignment(LUI.Alignment.Middle) end
      sb:SetRGBFromInt(C_HINT)
      sb:setText(sub)
      body:addElement(sb)
      local function cardStatus()
        if extraRef then return extraStatus(extraRef) end
        return true, true
      end
      local card = {ref = ref, br = br, zombie = cardSuffix == 'zombie', focused = false}
      local pc = lab.uiStyle == 'pc'
      local function paintCard()
        local active, state = card.active, card.selected
        local locked = not active
        local accent = pc and PC_SELECTED or C_ON
        local edge = state and accent or C_OFF
        if card.focused then edge = state and PC_SELECTED_FOCUS or PC_FOCUS end
        bord:SetRGBFromInt(edge)
        nm:SetRGBFromInt(locked and C_DIM or (state and accent or C_TXT))
        shot:SetAlpha(locked and 0.4 or ((state or card.focused) and 0.9 or 0.62))
        if pc and hasImage then
          pic:SetAlpha(locked and 0.38 or ((state or card.focused) and 1 or 0.74))
        end
      end
      function card.on(state)
        state = state and true or false
        local active, installed = cardStatus()
        if card.selected == state and card.active == active and card.installed == installed then return end
        if card.active ~= active or card.installed ~= installed then
          if extraRef then
            badge:setText(active and '移植' or (installed and '待重启' or '未安装'))
            sb:setText(active and '多人 · 已安装' or (installed and '已安装 · 重启后可选' or '未安装 · 点击下载'))
          end
          badge:SetRGBFromInt(active and 0xffffff or C_DIM)
          sb:SetRGBFromInt(active and C_HINT or C_DIM)
        end
        card.selected, card.active, card.installed = state, active, installed
        pcall(paintCard)
      end
      local function onCard()
        if type(pick) == 'function' then pick() commit() syncAll() return end
        local active = cardStatus()
        if extraRef and not active then
          menu:Wait(0).onComplete = function() selectTab('download') end
        else
          selectMap(ref) commit() syncAll()
        end
      end
      body:registerEventHandler('button_action', function()
        local ok, err = pcall(onCard)
        if not ok then rawset(_G, 'ProjectWZMPageError', 'menu:' .. tostring(err)) end
        return true
      end)
      cards[#cards + 1] = card
      card.on(false)
      if pc then card.paint = paintCard; lpBindFocus(body, card) end
      return body
    end

    local brCards, mpCards = fullscreen(), fullscreen()
    mapTab:addElement(brCards) mapTab:addElement(mpCards)
    for i, m in ipairs(BR_MAPS) do
      mapCard(brCards, 1, i, m.ref, m.name, '大逃杀 · 最多 ' .. tostring(m.count) .. ' 人', true, nil,
        function() st.brZombie = false selectMap(m.ref) end)
    end
    -- Third BR card: Zombie Royale on Rebirth (sub-mode zxp). It shares the real map ref and uses a separate selector flag.
    mapCard(brCards, 1, #BR_MAPS + 1, 'mp_mgl_escape4', '僵尸重生岛', '大逃杀 · 僵尸模式 · 最多 ' .. tostring(BR_MAPS[1].count) .. ' 人', true, nil,
      function() if st.map ~= 'mp_mgl_escape4' then selectMap('mp_mgl_escape4') end st.brZombie = true end, 'zombie')
    -- 多人组固定两行：第一行是 WZM 自带四图；第二行是移植图，状态随安装结果动态更新。
    local mg = rawget(_G, '__labMergeMapPacks')
    if type(mg) == 'function' then pcall(mg) end
    local extraRefs = {}
    for i = 1, #EXTRA_MAPS do extraRefs[EXTRA_MAPS[i].ref] = true end
    local mpList = {}
    for i = 1, #MP_MAPS do
      local r = MP_MAPS[i].ref
      if not extraRefs[r] then mpList[#mpList + 1] = { ref = r, name = MP_MAPS[i].name } end
    end
    for i = 1, #EXTRA_MAPS do
      local e = EXTRA_MAPS[i]
      mpList[#mpList + 1] = { ref = e.ref, name = e.name, extra = true }
    end
    local stockN, extraIndex = 0, 0
    for i, m in ipairs(mpList) do
      if m.extra then
        extraIndex = extraIndex + 1
        mapCard(mpCards, 2, extraIndex, m.ref, m.name, '多人 · 已安装', false, m.ref)
      else
        stockN = stockN + 1
        mapCard(mpCards, 1, stockN, m.ref, m.name, '多人 · ' .. tostring(#MP_MODES) .. ' 种玩法', false)
      end
    end
    local mapHint = mkLabel(mapTab, '', -780, 330, 1720, 40, 20, C_HINT, LUI.Alignment.Left)
    return function()
      for i = 1, #GAME_MODES do notify('game_' .. GAME_MODES[i][1], st.game == GAME_MODES[i][1]) end
      local br = (st.game == 'br')
      setVisible(brCards, br)
      setVisible(mpCards, not br)
      for i = 1, #cards do
        local c = cards[i]
        local z = st.brZombie == true
        c.on((c.br == br) and (st.map == c.ref) and ((c.zombie == true) == z))
      end
      local mn = br and ((st.brZombie and '重生岛 · 僵尸模式') or (brInfo(st.map) and brInfo(st.map).name or '')) or mapName(st.map)
      local modeTitle = br and '大逃杀' or '多人'
      local activeExtra = 0
      for i = 1, #EXTRA_MAPS do if extraStatus(EXTRA_MAPS[i].ref) then activeExtra = activeExtra + 1 end end
      modeHint:setText(modeTitle .. ' · ' .. tostring(br and (#BR_MAPS + 1) or (stockN + activeExtra)) .. ' 张可选')
      local tail = '      移植图 ' .. tostring(activeExtra) .. '/' .. tostring(#EXTRA_MAPS) .. ' 可用，安装、更新与删除在「下载」页。'
      mapHint:setText('已选 ' .. mn .. '  ·  ' .. (br and '大逃杀' or modeName(st.mpMode)) .. tail)
    end
  end

  panels.basic = function(host)
    local basic = fullscreen()
    host:addElement(basic)
    -- ============================================================ 基本
    local brBox, mpBox = fullscreen(), fullscreen()
    basic:addElement(brBox) basic:addElement(mpBox)

    -- 大逃杀：小队 / 总人数
    local gBr = fullscreen() brBox:addElement(gBr)
    mkLabel(gBr, '小队', -780, -390, 220, 40, 23, C_DIM, LUI.Alignment.Left)
    for i = 2, 4 do
      button(gBr, 'squad_' .. i, SQUAD_NAMES[i], -780 + (i - 2) * 300, -348, 284, 82,
        function() st.squad = i commit() syncAll() end, 24)
    end
    local pool = rawget(_G, 'ProjectWZMVerdanskPool')
    local note = pool and '' or (pool == false and '  ·  扩容未生效，请使用 32 人' or '  ·  48 人及以上首次使用需保存并重启')
    local countTitle = mkLabel(gBr, '总人数', -780, -240, 890, 40, 23, C_DIM, LUI.Alignment.Left)
    local extra = fullscreen()
    gBr:addElement(extra)
    local brPresets = { 32, 48, 64, 96 }
    for i, np in ipairs(brPresets) do
      button(np > 48 and extra or gBr, 'brc_' .. np, tostring(np) .. ' 人', -780 + (i - 1) * 225, -198, 209, 82, function()
        if np > 48 and st.map ~= 'mp_mgl_verdansk' then return end
        st.brCount = np commit() syncAll()
      end, 24)
    end
    local presetMap

    -- 多人：玩法 / 难度 / 双方人数
    local gMp = fullscreen() mpBox:addElement(gMp)
    mkLabel(gMp, '玩法', -780, -390, 220, 40, 23, C_DIM, LUI.Alignment.Left)
    for i, m in ipairs(MP_MODES) do
      local ref = m.ref
      local col = (i - 1) % 4
      local rowi = math.floor((i - 1) / 4)
      button(gMp, 'gm_' .. ref, m.name, -780 + col * 300, -348 + rowi * 84, 284, 74,
        function()
          local okMode = rawget(_G, 'ProjectWZMModeOK')
          if type(okMode) ~= 'function' or okMode(st.map, ref) then st.mpMode = ref end
          commit() syncAll()
        end, 21)
    end
    mkLabel(gMp, '人机难度', -780, 0, 220, 40, 23, C_DIM, LUI.Alignment.Left)
    for i = 1, #BOT_NAMES do
      local idx = i - 1
      button(gMp, 'bot_' .. idx, BOT_NAMES[i], -780 + (i - 1) * 300, 42, 284, 78,
        function() st.bots = idx commit() syncAll() end, 23)
    end
    mkLabel(gMp, '人机数量（我方 / 敌方）', -780, 160, 460, 40, 23, C_DIM, LUI.Alignment.Left)
    local fVal, eVal
    local function stepper(label, base, get, set)
      mkLabel(gMp, label, base, 202, 110, 40, 22, C_DIM, LUI.Alignment.Left)
      button(gMp, 'minus_' .. label, '－', base + 120, 194, 76, 64, function()
        set(math.max(0, get() - 1)) commit() syncAll()
      end, 26)
      local v = mkLabel(gMp, tostring(get()), base + 204, 198, 90, 56, 26, C_TXT, LUI.Alignment.Center)
      button(gMp, 'plus_' .. label, '＋', base + 300, 194, 76, 64, function()
        set(math.min(10, get() + 1)) commit() syncAll()
      end, 26)
      return v
    end
    fVal = stepper('我方', -780, function() return st.friendly end, function(v) st.friendly = v end)
    eVal = stepper('敌方', -380, function() return st.enemy end, function(v) st.enemy = v end)

    -- 你的阵营（PC 大厅同名项）：决定起图时主机被钉在哪一边（party_requestTeam），
    -- 也决定「我方人机」跟着谁。2 = 特别小组，1 = 战术核心。
    -- 阵营行上移 40：原地 y=342 会压到页面底部的汇总行（y=380 起）。
    mkLabel(gMp, '你的阵营', -780, 262, 260, 40, 23, C_DIM, LUI.Alignment.Left)
    local SIDES = { { 2, '特别小组' }, { 1, '战术核心' } }
    for i, s in ipairs(SIDES) do
      local v = s[1]
      button(gMp, 'side_' .. v, s[2], -780 + (i - 1) * 300, 302, 284, 78,
        function() st.side = v commit() syncAll() end, 23)
    end

    -- ============================================================ 战区（并入「基本」页）
    -- 内容全部由 part_br.lua 的 M.buildBrInto 画（同一 chunk 里后拼进来的分段文件）。
    -- 选战区模式时它就出现在「基本」页的下半部分；单独留一个「战区」页签等于同一份内容点两次。
    -- 这里只挂容器、切显隐、点选后刷新；写引擎 dvar 一律交给引导体，清单见 M.brWritePlan。
    -- y0=-100：上面两行是「小队 / 总人数」（-390~-116），战区第一行从这里往下排，不叠在一起。
    local brPage = fullscreen()
    brPage.id = 'lab_br'
    basic:addElement(brPage)
    local refreshBr = nil
    if type(M.buildBrInto) == 'function' then
      refreshBr = M.buildBrInto(brPage, lab, function()
        -- part_br 的「玩法 / 地图」行只写 lab.brMap；在这里把它接回真正起图用的
        -- st.map（同时保存/恢复每图人数），随后的 commit 会把 selectedMap 写回。
        local ref = lab.brMap
        if st.game == 'br' and type(ref) == 'string' and ref ~= st.map and brInfo(ref) then
          selectMap(ref)
        end
        commit() syncAll()
      end, -100)
    end

    local summary = mkLabel(basic, '', -780, 380, 1700, 48, 21, C_DIM, LUI.Alignment.Left)
    local brSyncSig
    return function()
      -- 战区内容在「基本」页里：只有「基本 + 战区模式」时才显示并刷新。
      local br = st.game == 'br'
      setVisible(brPage, br)
      if br and type(refreshBr) == 'function' then
        local bsig = tostring(lab.brMap) .. '|' .. tostring(lab.brDifficulty) .. '|' ..
          tostring(lab.brSpawn) .. '|' .. tostring(lab.brPlane) .. '|' ..
          tostring(lab.brLootTable) .. '|' .. tostring(lab.brAirdrop) .. '|' .. tostring(lab.brCircle)
        if bsig ~= brSyncSig then brSyncSig = bsig; refreshBr() end
      end
      setVisible(brBox, br)
      setVisible(mpBox, not br)
      setVisible(gMp, not br)
      for i = 2, 4 do notify('squad_' .. i, st.squad == i) end
      if presetMap ~= st.map then
        presetMap = st.map
        local vd = presetMap == 'mp_mgl_verdansk'
        setVisible(extra, vd)
        countTitle:setText('总人数' .. (vd and note or ''))
      end
      for i, np in ipairs(brPresets) do notify('brc_' .. np, st.brCount == np) end
      for i = 1, #MP_MODES do notify('gm_' .. MP_MODES[i].ref, st.mpMode == MP_MODES[i].ref) end
      for i = 0, #BOT_NAMES - 1 do notify('bot_' .. i, st.bots == i) end
      if fVal then fVal:setText(tostring(st.friendly)) end
      if eVal then eVal:setText(tostring(st.enemy)) end
      notify('side_2', (tonumber(st.side) or 2) == 2) notify('side_1', (tonumber(st.side) or 2) == 1)
      -- 汇总行：几 v 几 按滑杆算，不再固定显示 6v6
      local label = (brInfo(st.map) and brInfo(st.map).name or mapName(st.map)) ..
        '  ·  ' .. (br and (st.brZombie and '僵尸大逃杀' or '大逃杀') or modeName(st.mpMode))
      if br then
        label = label .. '  ·  队伍 ' .. st.squad .. '  ·  总人数 ' .. st.brCount
      else
        label = label .. '  ·  ' .. (st.friendly + 1) .. 'v' .. st.enemy ..
          '  ·  难度 ' .. (BOT_NAMES[st.bots + 1] or BOT_NAMES[1])
      end
      label = label .. '  ·  ' .. (st.third and '第三人称' or '第一人称')
      summary:setText(label)
    end
  end

  panels.adv = function(host)
    local adv = fullscreen()
    host:addElement(adv)
    -- ============================================================ 高级
    -- 规则行来自 part_match.lua：老外 RULES 的 13 条 + 我们原有的 4 条，两列排（每列 9 行）。
    -- 点选直接写 lab.matchRules 再 commit；commit 只覆盖页面自己管的七项。
    local rulesRows = rawget(_G, 'partRulesRows')
    if type(rulesRows) == 'function' then
      pcall(rulesRows, adv, -780, -400, 1800, lab, commit, 9)
    end
  end

  panels.match = function(host)
    local matchBox = fullscreen()
    host:addElement(matchBox)
    setVisible(matchBox, true)
    -- ============================================================ 对局（六项战斗增益 + 固定人机 + 视角）
    -- 删掉副标题后每张卡压到 196 高：四行共 -410..416，仍落在主卡片内。
    for i, row in ipairs(MATCH_ROWS) do
      local col = (i - 1) % 2
      local rowi = math.floor((i - 1) / 2)
      local x, y = -780 + col * 920, -410 + rowi * 210
      mkTile(matchBox, x, y, 880, 196, C_PANEL, 0.55)
      mkLabel(matchBox, row.title, x + 26, y + 14, 700, 44, 27, C_TXT, LUI.Alignment.Left)
      local n = #row.labels
      local w = (n <= 2) and 200 or 150
      for k = 1, n do
        local idx = k
        local id = row.ids and row.ids[k] or (row.key .. '_' .. k)
        button(matchBox, id, row.labels[k], x + 26 + (k - 1) * (w + 10), y + 92, w, 76,
          function() st[row.key] = row.vals[idx] commit() syncAll() end, 23)
      end
    end
    return function()
      for _, row in ipairs(MATCH_ROWS) do
        for k = 1, #row.vals do
          local id = row.ids and row.ids[k] or (row.key .. '_' .. k)
          notify(id, st[row.key] == row.vals[k])
        end
      end
    end
  end

  -- Only the active LAN tab needs a refresh subscription.
  local function registerLanTick(refreshLan)
    local lanTickAt = -1000
    local lanTickN = 0
    rawset(_G, 'ProjectWZMLanPageTick', function()
      if type(rawget(_G, 'ProjectWZMLanState')) ~= 'table' then return end
      local now = lpNowMs()
      if now > lanTickAt then
        if now - lanTickAt < 200 then return end
        lanTickAt = now
        lanTickN = 0
      else
        -- 时钟没前进（API 缺失/回拨）时按拍数兜底，不能把刷新永久卡死。
        lanTickN = lanTickN + 1
        if lanTickN < 60 then return end
        lanTickN = 0
      end
      pcall(refreshLan)
    end)
  end

  panels.join = function(host)
    local joinBox = fullscreen()
    host:addElement(joinBox)
    local joinStatus = mkLabel(joinBox, '', -780, -420, 1800, 40, 21, C_DIM, LUI.Alignment.Left)
    -- 左半：房间列表 + 搜索
    button(joinBox, 'lan_scan', '搜 索', -780, -376, 220, 66, function() sendLan('scan') end, 23)
    mkLabel(joinBox, '附近的房间', -540, -370, 320, 40, 21, C_HINT, LUI.Alignment.Left)
    local joinRows = {}
    for k = 1, 4 do
      local kk = k
      local rowBox = fullscreen()
      joinBox:addElement(rowBox)
      local y = -290 + (kk - 1) * 110
      mkTile(rowBox, -780, y, 1000, 96, C_PANEL, 0.55)
      local hostLab = mkLabel(rowBox, '', -756, y + 10, 560, 40, 24, C_TXT, LUI.Alignment.Left)
      local infoLab = mkLabel(rowBox, '', -756, y + 52, 700, 32, 19, C_DIM, LUI.Alignment.Left)
      local pingLab = mkLabel(rowBox, '', 30, y + 10, 150, 40, 20, C_DIM, LUI.Alignment.Right)
      button(rowBox, 'lan_join_' .. kk, '加入', 30, y + 30, 160, 56, function()
        local choice = joinRows[kk].choice
        if choice then sendLan('join', choice) end
      end, 22)
      setVisible(rowBox, false)
      joinRows[kk] = { box = rowBox, host = hostLab, info = infoLab, ping = pingLab }
    end
    local emptyBox = fullscreen() joinBox:addElement(emptyBox)
    mkLabel(emptyBox, '1. 两台手机连同一个 Wi-Fi，或开热点让对方连', -780, -280, 1000, 34, 20, C_HINT, LUI.Alignment.Left)
    mkLabel(emptyBox, '2. 主机在「局域网」页点「开启主机」，再回主菜单开始游戏', -780, -232, 1000, 34, 20, C_HINT, LUI.Alignment.Left)
    mkLabel(emptyBox, '3. 点「搜索」或直接输入主机 IP', -780, -184, 1000, 34, 20, C_HINT, LUI.Alignment.Left)

    -- 右半：直连 IP（UDP 单播，热点下同样可用）
    mkLabel(joinBox, '直连 IP', 300, -376, 320, 40, 23, C_DIM, LUI.Alignment.Left)
    mkTile(joinBox, 300, -320, 700, 96, C_PANEL, 0.55)
    if lab.lanTargetIp == nil or lab.lanTargetIp == '' then lab.lanTargetIp = '192.168.43.1' end
    local ipVal = mkLabel(joinBox, lab.lanTargetIp, 316, -306, 668, 68, 40, C_TXT, LUI.Alignment.Center)
    local function editIp(mode, ch)
      local ip = tostring(lab.lanTargetIp or '')
      if mode == 'del' then ip = ip:sub(1, math.max(0, #ip - 1))
      elseif mode == 'clr' then ip = ''
      elseif #ip < 15 then ip = ip .. ch end
      lab.lanTargetIp = ip
      commit() syncAll()
    end
    local KEY_X = { 300, 534, 768 }
    local KEYS = { '1', '2', '3', '4', '5', '6', '7', '8', '9', '.', '0', 'DEL' }
    for i, ch in ipairs(KEYS) do
      local col = (i - 1) % 3
      local rowi = math.floor((i - 1) / 3)
      local c = ch
      local key = (c == '.') and 'ip_dot' or ('ip_' .. c)
      button(joinBox, key, c, KEY_X[col + 1], -200 + rowi * 86, 226, 76, function()
        if c == 'DEL' then editIp('del') else editIp('add', c) end
      end, (c == 'DEL') and 24 or 30)
    end
    button(joinBox, 'ip_clr', 'CLR', 300, 150, 340, 76, function() editIp('clr') end, 24)
    button(joinBox, 'joinip', '加入', 654, 150, 340, 76, function()
      local ip = tostring(lab.lanTargetIp or '')
      if validIp(ip) then sendLan('joinip', ip) end
    end, 26)
    mkLabel(joinBox, '直连为 UDP 单播，热点下同样可用。', 300, 248, 700, 34, 19, C_HINT, LUI.Alignment.Left)
    local LAN_PRESETS = { '192.168.43.1', '172.20.10.1' }
    for i = 1, 3 do
      local pi = i
      button(joinBox, 'lan_p' .. pi, (pi == 3) and gatewayIp() or LAN_PRESETS[pi], KEY_X[pi], 296, 226, 64, function()
        lab.lanTargetIp = (pi == 3) and gatewayIp() or LAN_PRESETS[pi]
        commit() syncAll()
      end, 18)
    end

    local lastSig
    local function refreshJoin()
      local s = lanState()
      local hosting = (s.hosting == true) or (s.hosting == 1)
      local status = tostring(s.status or '搜索局域网 / 热点 …')
      local kind = kindName(s.kind)
      local ip = tostring(s.ip or '')
      local tgt = tostring(lab.lanTargetIp or '')
      local gw = gatewayIp()
      local servers = s.servers or {}
      local sig = status .. '|' .. kind .. '|' .. ip .. '|' .. tostring(hosting) .. '|' .. gw .. '|' .. tgt
      for k = 1, 4 do
        local srv = servers[k]
        if type(srv) == 'table' then
          sig = sig .. '|s' .. tostring(srv.choice) .. ':' .. tostring(srv.hostname or '未知主机') .. ':' .. tostring(srv.map or '') .. ':' ..
            tostring(srv.clients or 0) .. ':' .. tostring(srv.maxclients or 0) .. ':' .. tostring(srv.ping or '--')
        else
          sig = sig .. '|s-'
        end
      end
      if sig == lastSig then return end
      lastSig = sig
      joinStatus:setText(status .. '    类型 ' .. kind ..
        '    IP ' .. ((ip ~= '') and ip or '--') .. '    ' .. (hosting and '主机广播中' or '未在广播'))

      local n = 0
      for k = 1, 4 do
        local srv = servers[k]
        local r = joinRows[k]
        r.choice = srv and srv.choice and (tostring(srv.idx) .. '|' .. tostring(srv.choice)) or nil
        if type(srv) == 'table' then
          n = n + 1
          r.host:setText(tostring(srv.hostname or '未知主机'))
          r.info:setText(mapName(srv.map) .. '  ·  ' .. tostring(srv.clients or 0) .. '/' ..
            tostring(srv.maxclients or 0) .. ' 人')
          r.ping:setText('延迟 ' .. tostring(srv.ping or '--') .. ' ms')
          setVisible(r.box, true)
        else
          setVisible(r.box, false)
        end
      end
      setVisible(emptyBox, n == 0)

      ipVal:setText((tgt ~= '') and tgt or '(空)')
      notify('joinip', validIp(tgt))
      local p = panelPaint['lan_p3']
      if p then p.text:setText(gw) end
    end
    registerLanTick(refreshJoin)
    return refreshJoin
  end

  panels.lan = function(host)
    local lanTab = fullscreen()
    host:addElement(lanTab)
    local refreshLan
    -- ============================================================ 局域网（主机）
    -- 原版全屏 LAN PLAY 页拆进本地对局：只留主机开关、房间信息和玩家列表；
    -- 老外 LAN 页右半「加入」和「加入房间」页重复，按最新版 gfx.lua:1383-1457 的拆法删掉。
    mkTile(lanTab, -780, -430, 1020, 850, C_PANEL, 0.35)
    mkTile(lanTab, 260, -430, 780, 850, C_PANEL, 0.35)
    mkLabel(lanTab, '局域网主机', -750, -410, 500, 54, 32, C_TXT, LUI.Alignment.Left)
    mkLabel(lanTab, '同一 Wi-Fi / 热点：先开启主机，其他设备在「加入房间」搜索或输 IP。', -750, -354, 960, 36, 18, C_HINT, LUI.Alignment.Left)
    mkTile(lanTab, -750, -304, 960, 156, C_PANEL, 0.55)
    local lanAddr = mkLabel(lanTab, '本机 --', -726, -288, 900, 42, 24, C_TXT, LUI.Alignment.Left)
    local lanHostState = mkLabel(lanTab, '主机状态 --', -726, -242, 900, 38, 21, C_DIM, LUI.Alignment.Left)
    local lanHostDetail = mkLabel(lanTab, '', -726, -200, 900, 32, 18, C_HINT, LUI.Alignment.Left)
    button(lanTab, 'lan_host_on', '开启主机', -750, -134, 460, 76, function()
      local f = rawget(_G, 'ProjectWZMLanHost')
      if type(f) ~= 'function' then lab.lanHostErr = '缺少主机接口' refreshLan() return end
      local ok, err = f()
      lab.lanHostErr = ok and nil or tostring(err)
      refreshLan()
      -- 主机已开：只回 MainMenu 选图/模式，不盖 guest 房间层（房主不能用 guest 那张房页）。
      if ok then lab.lanRoomJoinAt = nil end
      if ok and type(closePage) == 'function' then closePage() end
    end, 26)
    button(lanTab, 'lan_host_off', '停止主机', -270, -134, 460, 76, function()
      local f = rawget(_G, 'ProjectWZMLanStop')
      if type(f) == 'function' then pcall(f) end
      lab.lanHostErr = nil
      refreshLan()
    end, 26)
    mkTile(lanTab, -750, -40, 960, 330, C_PANEL, 0.55)
    mkLabel(lanTab, '房间信息', -726, -22, 400, 44, 24, C_TXT, LUI.Alignment.Left)
    local lanRoomMap = mkLabel(lanTab, '', -726, 30, 900, 40, 22, C_TXT, LUI.Alignment.Left)
    local lanRoomMode = mkLabel(lanTab, '', -726, 74, 900, 40, 22, C_TXT, LUI.Alignment.Left)
    local lanRoomBots = mkLabel(lanTab, '', -726, 118, 900, 40, 22, C_TXT, LUI.Alignment.Left)
    local lanRoomSide = mkLabel(lanTab, '', -726, 162, 900, 40, 22, C_TXT, LUI.Alignment.Left)
    local lanRoomCount = mkLabel(lanTab, '', -726, 206, 900, 40, 22, C_TXT, LUI.Alignment.Left)
    mkLabel(lanTab, '关闭本页后，在主菜单点「开始游戏」即可用这个大厅开局。', -726, 262, 900, 36, 17, C_HINT, LUI.Alignment.Left)
    mkLabel(lanTab, '主机等待期间请勿再次点「开启主机」，避免重建大厅。', -750, 318, 960, 34, 17, C_HINT, LUI.Alignment.Left)
    mkLabel(lanTab, '玩家', 290, -410, 320, 54, 32, C_TXT, LUI.Alignment.Left)
    local lanCount = mkLabel(lanTab, '', 660, -398, 340, 42, 21, C_DIM, LUI.Alignment.Right)
    local lanPlayers
    local lanRows = {}
    -- 12 个真人槽（老外房上限 12，含人机时由开局逻辑另算）；8 槽会看不到后 4 人、也没法踢。
    for k = 1, 12 do
      local kk = k
      local box = fullscreen() lanTab:addElement(box)
      local y = -345 + (kk - 1) * 56
      mkTile(box, 290, y, 720, 50, C_PANEL, 0.55)
      local name = mkLabel(box, '', 308, y + 4, 330, 42, 20, C_TXT, LUI.Alignment.Left)
      local team = mkLabel(box, '', 638, y + 5, 116, 40, 16, C_DIM, LUI.Alignment.Left)
      local tag = mkLabel(box, '', 752, y + 5, 128, 40, 16, C_DIM, LUI.Alignment.Right)
      local kick
      if kk > 1 then
        kick = button(box, 'lan_kick_' .. kk, '踢出', 870, y + 4, 120, 42, function()
          local pl = lanPlayers()[kk]
          if not pl or pl.me or pl.host or not pl.idx or pl.idx < 1 or pl.xuid == nil then return end
          sendLan('lobby_kick', string.format('%d:%.17g', pl.idx, pl.xuid))
        end, 16)
        setVisible(kick, false)
      end
      setVisible(box, false)
      lanRows[kk] = { box = box, name = name, team = team, tag = tag, kick = kick }
    end
    local lanEmpty = mkLabel(lanTab, '等待其他玩家在「加入房间」页搜索并加入。', 290, 330, 720, 36, 18, C_HINT, LUI.Alignment.Left)
    local lanTabSig = nil
    lanPlayers = function()
      local list = {}
      local n = 0
      if type(Lobby) == 'table' and type(Lobby.GetCurrentNumLobbyMembers) == 'function' then
        local okN, v = pcall(lpLobbyMemberCount)
        if okN then n = tonumber(v) or 0 end
      end
      local ds = type(LUI) == 'table' and LUI.DataSourceInGlobalModel or nil
      if type(ds) == 'table' and type(ds.new) == 'function' then
        local meName = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
        for i = 0, math.min(n, 18) - 1 do
          local name, idx, xuid, mine, team
          local base = 'alwaysLoaded.activeParty.members.' .. i
          local okF, v = pcall(lpDsGet, ds, base .. '.gamertag')
          if okF then name = v end
          okF, v = pcall(lpDsGet, ds, base .. '.memberIndex')
          if okF then idx = tonumber(v) end
          okF, v = pcall(lpDsGet, ds, base .. '.xuid')
          if okF then xuid = tonumber(v) end
          okF, v = pcall(lpDsGet, ds, base .. '.isMyPlayer')
          if okF then mine = v end
          okF, v = pcall(lpDsGet, ds, base .. '.team')
          if okF then team = tonumber(v) end
          name = tostring(name or ''):gsub('%(.*$', '')
          -- 32 位 xuid 是上一局留下的人机，只列真人（老外 gfx.lua:2206-2211）。
          if xuid and xuid < 4294967296 then name = '' end
          if name ~= '' and not name:find('xhash', 1, true) and name:sub(1, 1) ~= '@' then
            list[#list + 1] = { name = name, host = (idx == 0), me = (mine == true) or (meName ~= '' and name == meName), idx = idx, xuid = xuid, team = team }
          end
        end
      end
      if #list == 0 then
        local nm = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
        if nm == '' and type(Lobby) == 'table' and type(Lobby.GetLobbyHostGamertag) == 'function' then
          local okH, v = pcall(lpLobbyHostTag)
          if okH then nm = tostring(v or '') end
        end
        if nm:find('xhash', 1, true) or nm:sub(1, 1) == '@' then nm = '' end
        if nm == '' then nm = '你' end
        local st0 = lanState()
        local host = rawget(_G, 'ProjectWZMLanHosting') == true or st0.hosting == true or st0.hosting == 1
        list[1] = { name = nm, host = host, me = true, idx = 0, team = tonumber(lab.side) }
      end
      return list
    end

    refreshLan = function()
      local s = lanState()
      local ready = (s.bridgeReady == true) or (s.bridgeReady == 1)
      local hosting = (s.hosting == true) or (s.hosting == 1)
      local hostFlag = rawget(_G, 'ProjectWZMLanHosting') == true
      local hostErr = tostring(rawget(_G, 'ProjectWZMLanHostErr') or rawget(_G, 'ProjectWZMLanStopErr') or lab.lanHostErr or '')
      local kind = kindName(s.kind)
      local ip = tostring(s.ip or '')
      local port = tostring(s.port or 26016)
      local players = lanPlayers()
      local mapRef = lab.selectedMap
      local brm = brInfo(mapRef)
      local sn = (brm and brm.name) or mapName(mapRef)
      local modeTxt = (st.game == 'br') and '大逃杀' or modeName(st.mpMode)
      local ff = tonumber(lab.friendlyBots) or tonumber(st.friendly) or 0
      local ee = tonumber(lab.enemyBots) or tonumber(st.enemy) or 0
      local sideTxt = (tonumber(lab.side) == 1) and '战术核心' or '特别小组'
      local iAmHost = false
      for i = 1, #players do
        if players[i].me and players[i].host then iAmHost = true end
      end
      local sig = tostring(ready) .. '|' .. tostring(hosting) .. '|' .. tostring(hostFlag) .. '|' .. hostErr .. '|' ..
        ip .. '|' .. port .. '|' .. kind .. '|' .. tostring(sn) .. '|' .. tostring(modeTxt) .. '|' .. tostring(st.game) .. '|' ..
        ff .. '/' .. ee .. '|' .. tostring(st.brCount) .. '|' .. tostring(st.squad) .. '|' ..
        tostring(st.bots) .. '|' .. sideTxt .. '|' .. tostring(#players)
      for i = 1, #players do
        sig = sig .. '|' .. players[i].name .. (players[i].host and '*' or '') .. (players[i].me and '#' or '') ..
          ':' .. tostring(players[i].idx or '') .. ':' .. tostring(players[i].team or '')
      end
      sig = sig .. '|host=' .. tostring(iAmHost)
      if sig == lanTabSig then return end
      lanTabSig = sig

      if ready then
        lanAddr:setText('本机 ' .. ip .. ':' .. port .. '    网络 ' .. kind)
        lanAddr:SetRGBFromInt(C_TXT)
      else
        lanAddr:setText('本机 --（桥未就绪）')
        lanAddr:SetRGBFromInt(C_DIM)
      end
      if hosting then
        lanHostState:setText('主机状态：正在应答局域网搜索')
        lanHostState:SetRGBFromInt(C_ON)
      elseif hostFlag then
        lanHostState:setText('主机状态：已开启，等待开局')
        lanHostState:SetRGBFromInt(C_ON)
      elseif hostErr ~= '' then
        lanHostState:setText('主机操作失败：' .. hostErr:sub(1, 44))
        lanHostState:SetRGBFromInt(C_DIM)
      elseif ready then
        lanHostState:setText('主机状态：未开启')
        lanHostState:SetRGBFromInt(C_DIM)
      else
        lanHostState:setText('主机状态：桥未就绪')
        lanHostState:SetRGBFromInt(C_DIM)
      end
      if st.game == 'br' then
        lanHostDetail:setText(hosting and '战区局域网：其余设备加入后由你点开始；地图与难度须先在此选好' or '支持多人 / 大逃杀；开启后请让朋友在「加入房间」搜索，或输入上方 IP')
      else
        lanHostDetail:setText(hosting and '其他设备可在「加入房间」搜索到本机' or '开启后请让朋友在「加入房间」搜索，或输入上方 IP')
      end
      lanRoomMap:setText('地图：' .. tostring(sn))
      lanRoomMode:setText('玩法：' .. tostring(modeTxt))
      if st.game == 'br' then
        lanRoomBots:setText('战区：总人数 ' .. tostring(tonumber(st.brCount) or 0) .. '  ·  小队 ' .. (SQUAD_NAMES[tonumber(st.squad or lab.squadSize or 0)] or '自动') .. '  ·  难度 ' .. (BOT_NAMES[(tonumber(lab.brDifficulty) or 0) + 1] or BOT_NAMES[1]))
      else
        lanRoomBots:setText('人机：我方 ' .. tostring(ff) .. ' / 敌方 ' .. tostring(ee) .. '  ·  难度 ' .. (BOT_NAMES[(tonumber(st.bots) or 0) + 1] or BOT_NAMES[1]))
      end
      lanRoomSide:setText('你的阵营：' .. sideTxt)
      local capTxt = (st.game == 'br') and ('上限 ' .. tostring(tonumber(st.brCount) or 0) .. ' 人') or '上限 12 人（含人机）'
      lanRoomCount:setText('房间人数：当前 ' .. tostring(#players) .. ' 人  ·  ' .. capTxt)
      lanCount:setText(tostring(#players) .. ' 名玩家')
      for k = 1, #lanRows do
        local pl = players[k]
        local r = lanRows[k]
        if pl then
          local tag = (pl.host and '房主' or '') .. ((pl.host and pl.me) and ' · ' or '') .. (pl.me and '你' or '')
          local teamTxt = (pl.team == 1) and '战术核心' or ((pl.team == 2) and '特别小组' or '')
          r.name:setText(pl.name)
          r.team:setText(teamTxt)
          r.team:SetRGBFromInt(pl.team == 1 and 0xc98b45 or (pl.team == 2 and 0x73aee0 or C_DIM))
          r.tag:setText(tag)
          r.tag:SetRGBFromInt(pl.host and C_ON or C_DIM)
          if r.kick then setVisible(r.kick, iAmHost and not pl.me and pl.host ~= true and (tonumber(pl.idx) or 0) > 0) end
          setVisible(r.box, true)
        else
          if r.kick then setVisible(r.kick, false) end
          setVisible(r.box, false)
        end
      end
      setVisible(lanEmpty, #players <= 1)
    end
    registerLanTick(refreshLan)
    return refreshLan
  end

  panels.download = function(host)
    -- ============================================================ 下载（第六页）
    -- 原来是独立菜单（labdownload）；现在只是这一页里的子页，不再 RequestAddMenu。
    -- 行布局/文案/按钮全部由 buildDownloadInto 画，菜单页入口也复用同一个函数。
    local dlBox = fullscreen()
    dlBox.id = 'lab_download'
    host:addElement(dlBox)
    local refreshDl = nil
    if type(M.buildDownloadInto) == 'function' then
      refreshDl = M.buildDownloadInto(dlBox, lab, function() if closePage then closePage() end end)
    end
    if type(refreshDl) == 'function' then
      local dlTickAt, dlTickN = -1000, 0
      rawset(_G, 'ProjectWZMDownloadTick', function()
        local now = lpNowMs()
        if now > dlTickAt then
          if now - dlTickAt < 500 then return end
          dlTickAt = now
          dlTickN = 0
        else
          dlTickN = dlTickN + 1
          if dlTickN < 120 then return end
          dlTickN = 0
        end
        pcall(refreshDl)
      end)
      pcall(refreshDl)
    end
  end

  local panel, panelKey, panelSync
  syncAll = function()
    local key = st.tab
    if key ~= panelKey then
      -- The private lobby shares the LUI element pool with this page.
      -- Release the previous tab before allocating its replacement.
      if panelKey == 'lan' or panelKey == 'join' then rawset(_G, 'ProjectWZMLanPageTick', nil) end
      if panelKey == 'download' then rawset(_G, 'ProjectWZMDownloadTick', nil) end
      if panel then panel:closeTree() end
      panelSync, panelPaint = nil, {}
      panel = fullscreen()
      panel.id = 'lab_local_panel_' .. key
      menu:addElement(panel)
      panelKey = key
      panelSync = panels[key](panel)
    end
    for _, t in ipairs(PAGE_TABS) do notify('ptab_' .. t[1], st.tab == t[1]) end
    notify('third_1', not st.third)
    notify('third_2', st.third)
    if panelSync then panelSync() end
  end
  selectTab = function(tab)
    if st.tab == tab then return end
    st.tab = tab
    commit()
    syncAll()
  end

  -- 右上角视角（保留）
  mkLabel(menu, '视角', 690, -520, 84, 44, 21, C_DIM, LUI.Alignment.Left)
  button(menu, 'third_1', '第一人称', 780, -528, 146, 84, function()
    st.third = false commit() syncAll()
  end, 21)
  button(menu, 'third_2', '第三人称', 932, -528, 146, 84, function()
    st.third = true commit() syncAll()
  end, 21)
  if lab.uiStyle == 'pc' then
    button(menu, 'advanced_options', '高级选项', 440, -528, 224, 84, function()
      menu:Wait(0).onComplete = function() M.openSettingsLayer(menu) end
    end, 22)
  end

  closePage = function()
    if menu.__labPageLayer then return end
    rawset(_G, 'ProjectWZMLanPageTick', nil)
    rawset(_G, 'ProjectWZMDownloadTick', nil)
    lab.mapChoiceButton = nil
    if closeLayer then closeLayer() return end
    pcall(MenuBuilder.LoadFile, 'MainMenuMobile')
    FenceGroups.MainMenuMobile = nil
    local ok = pcall(LUI.FlowManager.RequestAddMenu, 'MainMenuMobile', false, false, 0)
    if not ok then pcall(LUI.FlowManager.RequestLeaveMenuByName, 'labmodeselect', false) end
  end
  local nb = findById(menu, 'MobileBackButton')
  if nb then pcall(function() nb:registerEventHandler('button_action', function() closePage() return true end) end) end
  for _, ev in ipairs({ 'back', 'menu_back', 'ui_back', 'menu_backbutton', 'on_back', 'button_secondary' }) do
    pcall(function() menu:registerEventHandler(ev, function() closePage() return true end) end)
  end

  -- Room overlay must exist during this build so its buttons join the menu touch tree.
  -- Later-added UIElement siblings are drawn but never receive button_action (runtime).
  if not closeLayer and type(M.buildRoom) == 'function' then
    local okRoom, roomUI = pcall(M.buildRoom, menu)
    if okRoom and roomUI then
      setVisible(roomUI, false)
      menu.__labRoomHiddenUI = roomUI
    end
  end
  if type(M.partRulesDefaults) == 'function' then pcall(M.partRulesDefaults, lab) end
  commit()
  syncAll()
  return menu
end

M.build = build
function M.openSelectionLayer(owner, tab)
  return mountPage(owner, function(close) return build(0, tab, close) end)
end
-- 只有私人大厅打开选择层时才强制多人模式，首页选图和管理局域网要保留当前玩法。
function M.openHomeLayer(owner, tab)
  return mountPage(owner, function(close) return build(0, nil, close, tab) end)
end
-- 页面骨架给 part_*.lua 复用（自己再拼一份 mobilegmsmenu 会跟这里的清理逻辑走偏）。
M.nativeBase = nativeBase
M.viewportFit = viewportFit

-- ============================================================================
-- 下载管理：行布局只写一份（buildDownloadInto），两个入口共用
--   1. 本地对局页左栏第六个页签「下载」——同一页里的子页，不再开菜单；
--   2. 大厅「下载」按钮 → labdownload 菜单（薄壳，M.buildDownload）。
-- 坐标仍是 0.5 锚点 + 绝对像素，字号走 px/TS。
-- ============================================================================
local function buildDownloadInto(parent, lab, done)
  if parent == nil or type(lab) ~= 'table' then return nil end
  pageScale()
  done = done or function() end

  local function dbtn(p, key, label, x, y, w, h, fn, size)
    local e = LUI.UIButton.new()
    e.id = key
    e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
    local fill = LUI.UIImage.new()
    fill:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
    fill:SetRGBFromInt(C_OFF)
    e:addElement(fill)
    local t = LUI.UIText.new()
    t:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(6 - w / 2), px(w / 2 - 6), px(-h / 2), px(h / 2))
    t:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
    t:SetFontSize(px((size or 22) * TS))
    t:SetAlignment(LUI.Alignment.Center)
    if t.SetVerticalAlignment and LUI.Alignment.Middle then t:SetVerticalAlignment(LUI.Alignment.Middle) end
    t:SetRGBFromInt(C_TXT)
    t:setText(label)
    e:addElement(t)
    e:registerEventHandler('button_action', function()
      local ok, err = pcall(fn)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'dl:' .. tostring(err)) end
      return true
    end)
    p:addElement(e)
    local b = lpButtonPaint(e, fill, t)
    b.el = e
    return b
  end

  -- Two columns x three rows keep all six entries visible without nesting another scroll area in this subpage.
  local X0, W, GAP = -800, 884, 16
  local rows = {
    { name = '佛丹斯科', ref = 'mp_mgl_verdansk', note = '大逃杀 · 引擎 CDN 下载', size = '约 3.4 GB', engine = true },
    { name = '货船', ref = 'mp_mgl_shipment_iw9', note = '经典移植 · 本机转制', size = '约 37 MB' },
    { name = '酒店', ref = 'mp_mgl_luxury', note = '经典移植 · 本机转制', size = '约 186 MB' },
    { name = '废料场', ref = 'mp_scrapyard_mobile', note = '经典移植 · 本机转制', size = '约 138 MB' },
    { name = '像素贫民窟', ref = 'mp_mgl_favela_alt', note = '经典移植 · 像素风', size = '约 320 MB' },
    { name = '核弹小镇', ref = 'mp_mgl_nuketown', note = '经典移植 · 复用工地地图槽', size = '约 376 MB' },
  }
  local labels, btns, removes = {}, {}, {}
  local refresh
  for i, r in ipairs(rows) do
    local col = (i - 1) % 2
    local rowi = math.floor((i - 1) / 2)
    local x = X0 + col * (W + GAP)
    local y = -388 + rowi * 158
    mkTile(parent, x, y, W, 146, C_PANEL, 0.55)
    local thumb = LUI.UIImage.new()
    thumb:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x + 16), px(x + 186), px(y + 16 + YOFF), px(y + 130 + YOFF))
    thumb:SetRGBFromInt(0x1f3a4d)
    thumb:SetAlpha(0.8)
    parent:addElement(thumb)
    local pic = LUI.UIImage.new()
    pic:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x + 16), px(x + 186), px(y + 16 + YOFF), px(y + 130 + YOFF))
    pcall(function()
      local mp = rawget(_G, 'MP')
      if type(mp) == 'table' and type(mp.GetLobbyMapImage) == 'function' then
        pic:setImage(RegisterMaterial(mp.GetLobbyMapImage(r.ref)))
      end
    end)
    parent:addElement(pic)
    mkLabel(parent, r.name, x + 202, y + 10, 420, 42, 26, C_TXT, LUI.Alignment.Left)
    mkLabel(parent, r.note, x + 202, y + 52, 420, 30, 18, C_HINT, LUI.Alignment.Left)
    labels[i] = mkLabel(parent, '', x + 202, y + 88, 440, 36, 20, C_DIM, LUI.Alignment.Left)
    local idx = i
    local primaryX = r.engine and (x + W - 132) or (x + W - 252)
    btns[i] = dbtn(parent, 'dl_' .. i, '安装', primaryX, y + 40, 116, 66, function()
      if rows[idx].engine then
        local req = rawget(_G, 'ProjectWZMCdnRequest')
        if type(req) == 'function' then pcall(req, rows[idx].ref) end
        if refresh then refresh() end
        return
      end
      local om = rawget(_G, 'ProjectWZMOldMapState')
      -- The installer serves one request at a time: a click on another row while one runs would only be
      -- refused by the pump, and the pending hint it leaves behind would never clear.
      if type(om) == 'table' and (om.phase == 'recipe' or om.phase == 'build') then return end
      lab.pendingOldMap = rows[idx].ref
      lab.oldMapReq = rows[idx].ref
      if refresh then refresh() end
    end, 21)
    if not r.engine then
      removes[i] = dbtn(parent, 'dlrm_' .. i, '删除', x + W - 124, y + 40, 112, 66, function()
        local om = rawget(_G, 'ProjectWZMOldMapState')
        if type(om) == 'table' and om.ref == rows[idx].ref and (om.phase == 'recipe' or om.phase == 'build') then return end
        lab.pendingOldMap = 'remove:' .. rows[idx].ref
        lab.pendingOldMapRemove = rows[idx].ref
        lab.pendingOldMapRemoveAt = os.time()
        lab.oldMapReq = nil
        if refresh then refresh() end
      end, 21)
    end
  end

  mkLabel(parent, '经典移植图可在此安装、更新或删除；操作完成后重启游戏，让地图钩子与选图列表重新装载。',
    X0, 92, 1780, 32, 19, C_HINT, LUI.Alignment.Left)
  local omLine = mkLabel(parent, '', X0, 134, 1780, 32, 18, C_DIM, LUI.Alignment.Left)

  local function setButton(b, label, active, hidden)
    b.text:setText(label or '')
    if b.pc then
      lpSelectButton(b, active and true or false, hidden)
    else
      pcall(lpSetFillRGB, b.fill, active and C_ON or C_OFF)
    end
    if b.el then
      if b.el.SetAlpha then pcall(b.el.SetAlpha, b.el, hidden and 0 or 1) end
      if b.el.SetButtonDisabled then pcall(b.el.SetButtonDisabled, b.el, hidden and true or false) end
    end
  end

  refresh = function()
    local upd = rawget(_G, 'ProjectWZMCdnRefresh')
    if type(upd) == 'function' then pcall(upd) end
    local info = rawget(_G, 'ProjectWZMCdnState')
    local st = type(info) == 'table' and info or {}
    local om = rawget(_G, 'ProjectWZMOldMapState')
    if type(om) ~= 'table' then om = nil end
    local ready = {}
    local raw = rawget(_G, 'ProjectWZMOldMapsReady')
    if type(raw) == 'table' then for i = 1, #raw do ready[raw[i]] = true end end
    if type(lab.mapPacks) == 'table' then for k, v in pairs(lab.mapPacks) do if v then ready[k] = true end end end
    for i, r in ipairs(rows) do
      local text, on, btn, canRemove, removeLabel, hidePrimary, primaryOn = '未安装', false, '安装', false, '删除', false, false
      if r.engine then
        local s = st[r.ref]
        if s == 'installed' then text, on, btn = '已安装', true, '已安装'
        elseif s == 'downloading' then text, btn = '下载中', '下载中'
        elseif s == 'pending' then text, btn = '等待下载', '等待中'
        else text, btn = '未安装', '请求下载' end
      else
        local packed = ready[r.ref] == true
        local blockedMap = rawget(_G, 'ProjectWZMOldMapsBlocked')
        if type(blockedMap) ~= 'table' then rawset(_G, 'ProjectWZMOldMapsBlocked', {}); blockedMap = rawget(_G, 'ProjectWZMOldMapsBlocked') end
        local blocked = blockedMap[r.ref] or nil
        if blocked then packed = false end
        local mine = om ~= nil and om.ref == r.ref
        local busy = mine and (om.phase == 'recipe' or om.phase == 'build')
        local pending = lab.oldMapReq == r.ref and not (mine and (om.phase == 'done' or om.phase == 'error'))
        local removing = lab.pendingOldMapRemove == r.ref and not pending
        if mine and om.phase == 'done' then lab.oldMapReq = nil; packed = true ready[r.ref] = true end
        if mine and om.phase == 'error' then lab.oldMapReq = nil end
        -- Removal is asynchronous (probe refreshes once files are gone); timeout only clears our UI hint, never blocks install.
        if removing and (not packed or os.time() - (tonumber(lab.pendingOldMapRemoveAt) or 0) > 12) then
          lab.pendingOldMapRemove = nil
          lab.pendingOldMapRemoveAt = nil
          removing = false
        end
        if busy then
          text, btn, on = string.format('处理中 %d%%', tonumber(om.pct) or 0), '请稍候', packed
        elseif pending then
          text, btn, on = '准备安装…', '请稍候', packed
        elseif removing then
          text, btn, on = '正在删除…', '请稍候', true
          hidePrimary = true
        elseif mine and om.phase == 'error' then
          text = (packed and '更新失败：' or '安装失败：') .. tostring(om.err or ''):sub(1, 24)
          btn = '重试'
        elseif blocked == 'BITVELA_VARIANT_UNKNOWN' then
          text, btn = '等待确认 GPU 着色器变体 · 重启后生效', '重启游戏'
        elseif blocked == 'BITVELA_NONBINDLESS' then
          text = '当前 GPU 着色器变体不兼容此图 · 已停用'
          btn = '不可用'
          hidePrimary = true
        elseif blocked then
          text, btn = '着色器包不完整 · 请重新安装', '重新安装'
        elseif packed then
          text, on, btn, canRemove = '已安装' .. (mine and om.phase == 'done' and ' · 重启后生效' or ''), true, '更新', true
        end
        if mine and om.phase == 'done' then text, on, btn, canRemove = '已安装 · 重启后生效', true, '更新', true end
      end
      labels[i]:setText(text .. '    ·    ' .. r.size)
      labels[i]:SetRGBFromInt(on and C_ON or C_DIM)
      setButton(btns[i], btn, on, hidePrimary)
      if removes[i] then setButton(removes[i], '删除', false, not canRemove) end
    end
    local n = 0
    for k, v in pairs(ready) do if v then n = n + 1 end end
    local ph = om and tostring(om.phase or '') or ''
    local pct = om and (tonumber(om.pct) or 0) or 0
    local s2 = '安装器：' .. (ph == '' and '待机' or (ph .. ' ' .. pct .. '%'))
    s2 = s2 .. '　已安装 ' .. tostring(n) .. ' 张'
    if om and tostring(om.err or '') ~= '' then s2 = s2 .. '　错误：' .. tostring(om.err):sub(1, 44) end
    omLine:setText(s2)
  end
  return refresh
end

M.buildDownloadInto = buildDownloadInto

return M
