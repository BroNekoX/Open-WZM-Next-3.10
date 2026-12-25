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
                      { ref = 'mp_mgl_verdansk', name = '佛丹斯科', count = 120 } }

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

-- 高亮写入与 pcall 共用同一函数：避免每次同步现建闭包。
local function lpSetPaintColors(fill, text, on)
  fill:SetRGBFromInt(on and C_ON or C_OFF)
  text:SetRGBFromInt(on and C_TXT_ON or C_TXT)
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
-- 深度/兄弟上限与原遍历一致（findById 6/80，M.find 8/200）；单字段抛错时仍按旧语义继续。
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

local LP_STRIP_IDS = { 'GameModeCardGrid', 'JoinWithCodeButton', 'MobileGMSSquadSizeGroup',
                       'MobileGMSGameModeDescription', 'ConfirmButton', 'TabsPlaceholder',
                       'GradientRight', 'GridFadeMask', 'MobileGenericHeader' }
local function lpRemoveFromParent(e) e:RemoveFromParent() end
local function lpSetText(e, v) e:setText(v) end
local function lpSetAlpha(e, a) e:SetAlpha(a) end

local function nativeBase(controller, title)
  local ok, nav = pcall(MenuBuilder.BuildRegisteredType, 'mobilegmsmenu', {})
  local menu
  if ok and nav then menu = nav
  else menu = MenuBuilder.BuildRegisteredType('uielement', controller or 0) menu.id = 'LabModeSelect' end
  if ok and nav then
    for i = 1, #LP_STRIP_IDS do
      local e = findById(menu, LP_STRIP_IDS[i])
      if e then pcall(lpRemoveFromParent, e) end
    end
    local t = findById(menu, 'MenuTitle')
    if t then pcall(lpSetText, t, title) end
    local ic = findById(menu, 'Icon')
    if ic then pcall(lpSetAlpha, ic, 0) end
  end
  return menu
end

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
local SCORE_OPTS = { { 0, '默认' }, { 50, '50' }, { 75, '75' }, { 100, '100' },
                     { 150, '150' }, { 200, '200' }, { 300, '300' } }
local MIN_OPTS   = { 5, 10, 15, 20, 25, 30 }
local START_OPTS = { 5, 10, 15, 20, 30 }
local SPAWN_OPTS = { { 0, '关' }, { 0.5, '0.5 秒' }, { 1, '1 秒' },
                     { 1.5, '1.5 秒' }, { 2, '2 秒' } }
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
local RULE_DEFS = {
  { key = 'score', title = '分 数 上 限', opts = SCORE_OPTS },
  { key = 'minutes', title = '对 局 时 长', opts = (function() local t = {} for i, v in ipairs(MIN_OPTS) do t[i] = { v, v .. ' 分' } end return t end)() },
  { key = 'start', title = '开局倒计时', opts = (function() local t = {} for i, v in ipairs(START_OPTS) do t[i] = { v, v .. ' 秒' } end return t end)() },
  { key = 'spawn', title = '重 生 无 敌', opts = SPAWN_OPTS },
  { key = 'lastStand', title = '最 后 一 搏', opts = { { 0, '关' }, { 1, '开' } } },
  { key = 'armor', title = '护 甲', opts = { { 0, '关' }, { 1, '开' } } },
  { key = 'radar', title = '雷达显示常开', opts = { { 0, '关' }, { 1, '开' } } },
}

local function build(controller)
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  if type(lab) ~= 'table' then return nil end
  pageScale()
  local MP_MAPS  = rawget(_G, 'ProjectWZMMPMaps') or {}
  local MP_MODES = rawget(_G, 'ProjectWZMMPModes') or {}

  local menu = nativeBase(controller, '本地对局')

  local paint, syncers = {}, {}
  local closePage
  local refreshLan
  local function syncAll() for i = 1, #syncers do pcall(syncers[i]) end end
  -- 稳态同步只改变化项：p.on 记录上次已写进引擎的高亮态，同上就跳过两次 SetRGBFromInt。
  local function notify(key, on)
    local p = paint[key]
    if not p then return end
    on = on and true or false
    if p.on == on then return end
    if pcall(lpSetPaintColors, p.fill, p.text, on) then p.on = on end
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
    paint[key] = { fill = fill, text = t, on = false }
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
    if nativeOps and op ~= 'scan' then
      local ready = rawget(_G, 'ProjectWZMSystemLinkReady')
      if type(ready) == 'function' then pcall(ready) end
    end
    -- stop-host schedules xstartprivateparty +1s; a join in that window would have its
    -- freshly joined party wiped by the stale timer (join succeeds, then 20s later
    -- “无法连接到主机”). The join intent must cancel that one-shot before any command.
    if op == 'join' or op == 'joinip' then
      -- 连点/在局内重进会向引擎重复提交 join（RC64 [rejoin] 记录旧版会直接崩）。已是 guest 或在 3 秒内只保留第一次请求。
      local now = os.time()
      local st = lanState()
      local lastJoin = tonumber(lab.lanJoinIssuedAt) or 0
      local alreadyGuest = tonumber(st.partyActive) == 1 and tonumber(st.partyHost) ~= 1
      if alreadyGuest or (now - lastJoin >= 0 and now - lastJoin < 3) then
        if type(lab.__lanLog) == 'function' then pcall(lab.__lanLog, 'lan-join', alreadyGuest and 'ignored: already in a party' or 'ignored: join debounce') end
        return
      end
      lab.lanJoinIssuedAt = now
      if rawget(_G, 'ProjectWZMLanRestartPartyAt') then
        rawset(_G, 'ProjectWZMLanRestartPartyAt', nil)
        if type(lab.__lanLog) == 'function' then pcall(lab.__lanLog, 'lan-restart', 'cancelled by join') end
      end
      rawset(_G, 'ProjectWZMLanHosting', false)
      lab.lanRoomDismissed = false
      lab.lanRoomJoinAt = now
    end
    lab.lanCmdSeq = (tonumber(lab.lanCmdSeq) or 0) + 1
    local a = ''
    if arg ~= nil then a = tostring(arg) end
    local msg = tostring(lab.lanCmdSeq) .. '|' .. op .. '|' .. a
    if nativeOps then
      rawset(_G, 'ProjectWZMLanCmd', msg)
      -- 同一条 join 还要把上一间 host 的 JS 记忆关掉；走已有的 admin 出口，序号沿用同一个。
      if op == 'join' or op == 'joinip' then lab.lanAdminCmd = tostring(lab.lanCmdSeq) .. '|lanhost|0' end
    else lab.lanAdminCmd = msg end
    -- 点了加入就回 MainMenu：Lab.lanRoomTick 会立刻盖房间层（lanRoomJoinAt 窗口内
    -- 即使 n=1 也显示“正在加入”），不让玩家再看到会闪的原生大厅。
    if (op == 'join' or op == 'joinip') and type(closePage) == 'function' then closePage() end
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
    tab      = lab.pageTab,
    game     = lab.gameMode or (isMPref(lab.selectedMap) and 'mp' or 'br'),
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
  -- 旧版本给重生岛存的是 32，看起来像「上限被砍到 32」；这里升回 48。
  if st.map == 'mp_mgl_escape4' and st.brCount == 32 then st.brCount = 48 end

  local function clampCounts()
    local ff, ee = tonumber(st.friendly) or 0, tonumber(st.enemy) or 0
    if ff < 0 then ff = 0 elseif ff > 10 then ff = 10 end
    if ee < 0 then ee = 0 elseif ee > 10 then ee = 10 end
    -- 两侧都为 0 是合法选择；不要再悄悄改回 1 个敌人（6.6.0 实测 0/0 能进图）。
    st.friendly, st.enemy = ff, ee
    if st.map == 'mp_mgl_verdansk' and st.brCount > 32 then st.brCount = 32 end
    if st.game == 'br' and st.brCount < 2 then st.brCount = 2 end
  end

  -- 切图前先把当前 BR 图的人数存回 brCounts，切到另一张 BR 图时读回它自己的
  -- 已存人数（没存过就沿用当前值，再由 clampCounts 按新图上限夹）。否则
  -- 选了佛丹斯克会把 48/64 夹成 32，再切回重生岛时把用户设置覆盖成 32。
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
      if n then st.brCount = n end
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
    lab.mpMode        = (st.game == 'br') and 'br'
                        or ((st.mpMode ~= 'br' and st.mpMode) or (MP_MODES[1] and MP_MODES[1].ref) or 'war')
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
    local b = brInfo(st.map)
    if b then
      lab.brCounts = lab.brCounts or {}
      lab.brCounts[st.map] = st.brCount
    end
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
      function() st.tab = t[1] commit() syncAll() end, 24)
  end
  button(menu, 'done', '完成', -1068, 332, 228, 88, function()
    commit() closePage()
  end, 29)

  -- 主卡片
  mkTile(menu, -804, -445, 1884, 875, C_PANEL, 0.9)
  local basic, adv, matchBox = fullscreen(), fullscreen(), fullscreen()
  menu:addElement(basic) menu:addElement(adv) menu:addElement(matchBox)
  local lanTab = fullscreen() menu:addElement(lanTab)

  -- ============================================================ 地图
  -- 这一页只做两件事：选模式（大逃杀 / 多人）、选地图（卡片）。
  -- 卡片按模式分两组，切模式只切显隐，不重建菜单。
  local mapTab = fullscreen()
  menu:addElement(mapTab)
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
    pic:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2 + 8), px(CW2 + CARD_W - 8), px(CH2 + 8), px(CH2 + CARD_H - 100))
    pic:SetAlpha(0)
    body:addElement(pic)
    pcall(function()
      local mp = rawget(_G, 'MP')
      if type(mp) == 'table' and type(mp.GetLobbyMapImage) == 'function' then
        pic:setImage(RegisterMaterial(mp.GetLobbyMapImage(ref)))
        pic:SetAlpha(1)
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
    local function paintCard(state)
      local active, installed = cardStatus()
      local locked = not active
      if extraRef then
        badge:setText(active and '移植' or (installed and '待重启' or '未安装'))
        sb:setText(active and '多人 · 已安装' or (installed and '已安装 · 重启后可选' or '未安装 · 点击下载'))
      end
      badge:SetRGBFromInt(locked and C_DIM or 0xffffff)
      sb:SetRGBFromInt(locked and C_DIM or C_HINT)
      bord:SetRGBFromInt(state and C_ON or C_OFF)
      nm:SetRGBFromInt(locked and C_DIM or (state and C_ON or C_TXT))
      shot:SetAlpha(locked and 0.4 or (state and 0.9 or 0.62))
    end
    local cardSig = nil
    local function on(state)
      state = state and true or false
      local active, installed = cardStatus()
      local sig = tostring(state) .. '|' .. tostring(active) .. '|' .. tostring(installed)
      if cardSig == sig then return end
      if pcall(paintCard, state) then cardSig = sig end
    end
    local function onCard()
      if type(pick) == 'function' then pick() commit() syncAll() return end
      local active = extraRef and extraStatus(extraRef) or true
      if extraRef and not active then
        st.tab = 'download' commit() syncAll()
      else
        selectMap(ref) commit() syncAll()
      end
    end
    body:registerEventHandler('button_action', function()
      local ok, err = pcall(onCard)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'menu:' .. tostring(err)) end
      return true
    end)
    cards[#cards + 1] = { ref = ref, br = br, zombie = cardSuffix == 'zombie', on = on }
    on(false)
    return body
  end

  local brCards, mpCards = fullscreen(), fullscreen()
  mapTab:addElement(brCards) mapTab:addElement(mpCards)
  for i, m in ipairs(BR_MAPS) do
    mapCard(brCards, 1, i, m.ref, m.name, '大逃杀 · ' .. tostring(m.count) .. ' 人', true, nil,
      function() st.brZombie = false selectMap(m.ref) end)
  end
  -- Third BR card: Zombie Royale on Rebirth (sub-mode zxp). It shares the real map ref and uses a separate selector flag.
  mapCard(brCards, 1, #BR_MAPS + 1, 'mp_mgl_escape4', '僵尸重生岛', '大逃杀 · 僵尸模式 · ' .. tostring(BR_MAPS[1].count) .. ' 人', true, nil,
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
  mkLabel(gBr, '总人数', -780, -240, 220, 40, 23, C_DIM, LUI.Alignment.Left)
  local brPresets = (st.map == 'mp_mgl_verdansk') and { 16, 24, 32 } or { 32, 48, 64 }
  for i, np in ipairs(brPresets) do
    button(gBr, 'brc_' .. np, tostring(np) .. ' 人', -780 + (i - 1) * 300, -198, 284, 82, function()
      st.brCount = np commit() syncAll()
    end, 24)
  end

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

  -- ============================================================ 高级
  -- 规则行来自 part_match.lua：老外 RULES 的 13 条 + 我们原有的 4 条，两列排（每列 9 行）。
  -- 点选直接写 lab.matchRules 再 commit；commit 只覆盖页面自己管的七项。
  if type(M.partRulesDefaults) == 'function' then pcall(M.partRulesDefaults, lab) end
  local rulesRows = rawget(_G, 'partRulesRows')
  if type(rulesRows) == 'function' then
    pcall(rulesRows, adv, -780, -400, 1800, lab, commit, 9)
  end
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

  -- ============================================================ 加入房间
  local joinBox = fullscreen() menu:addElement(joinBox)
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
      local s = lanState()
      local srv = (s.servers or {})[kk]
      if srv then sendLan('join', tostring(srv.idx or (kk - 1))) end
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

  -- 只改文字/颜色：房间列表、状态行、直连 IP、局域网主机的房间信息/玩家列表都靠这里刷新
  refreshLan = function()
    local s = lanState()
    local ready = (s.bridgeReady == true) or (s.bridgeReady == 1)
    local hosting = (s.hosting == true) or (s.hosting == 1)
    local hostFlag = rawget(_G, 'ProjectWZMLanHosting') == true
    local hostErr = tostring(rawget(_G, 'ProjectWZMLanHostErr') or rawget(_G, 'ProjectWZMLanStopErr') or lab.lanHostErr or '')
    local kind = kindName(s.kind)
    local ip = tostring(s.ip or '')
    local port = tostring(s.port or 26016)
    local status = tostring(s.status or '搜索局域网 / 热点 …')
    local tgt = tostring(lab.lanTargetIp or '')
    local gw = gatewayIp()
    local servers = s.servers or {}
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
    -- sig 必须覆盖下面每个控件的输入（含状态行/服务器/网关/页面的 st.game）；
    -- 漏一项就只变那一项时卡住不刷新。旧实现在比较前每拍都写状态行和扫描行。
    local sig = tostring(ready) .. '|' .. tostring(hosting) .. '|' .. tostring(hostFlag) .. '|' .. hostErr .. '|' ..
      status .. '|' .. ip .. '|' .. port .. '|' .. kind .. '|' .. gw .. '|' .. tostring(sn) .. '|' ..
      tostring(modeTxt) .. '|' .. tostring(st.game) .. '|' .. ff .. '/' .. ee .. '|' ..
      tostring(st.brCount) .. '|' .. tostring((tonumber(st.bots) or 0)) .. '|' .. sideTxt .. '|' .. tostring(#players)
    for k = 1, 4 do
      local srv = servers[k]
      if type(srv) == 'table' then
        sig = sig .. '|s' .. tostring(srv.hostname or '未知主机') .. ':' .. tostring(srv.map or '') .. ':' ..
          tostring(srv.clients or 0) .. ':' .. tostring(srv.maxclients or 0) .. ':' .. tostring(srv.ping or '--')
      else
        sig = sig .. '|s-'
      end
    end
    sig = sig .. '|t' .. tgt
    for i = 1, #players do
      sig = sig .. '|' .. players[i].name .. (players[i].host and '*' or '') .. (players[i].me and '#' or '') ..
        ':' .. tostring(players[i].idx or '') .. ':' .. tostring(players[i].team or '')
    end
    sig = sig .. '|host=' .. tostring(iAmHost)
    if sig == lanTabSig then return end
    lanTabSig = sig

    joinStatus:setText(status .. '    类型 ' .. kind ..
      '    IP ' .. ((ip ~= '') and ip or '--') .. '    ' .. (hosting and '主机广播中' or '未在广播'))

    local n = 0
    for k = 1, 4 do
      local srv = servers[k]
      local r = joinRows[k]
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
    local p = paint['lan_p3']
    if p then p.text:setText(gw) end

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
      lanRoomBots:setText('战区：总人数 ' .. tostring(tonumber(st.brCount) or 0) .. '  ·  小队 ' .. (SQUAD_NAMES[tonumber(st.squad or lab.squadSize or 0)] or '自动') .. '  ·  难度 ' .. (BOT_NAMES[(tonumber(st.bots) or 0) + 1] or BOT_NAMES[1]))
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

  -- 局域网实时刷新：JS 心跳（600 ms）推状态；不必每个泵拍都把整张 DataSource 名单
  -- 重读一遍（旧版约 580 次/秒，7 个页签都跑）。只在 lan/join 页且 200ms 内至多一次；
  -- 切页/点按钮仍走 syncAll 立即刷新。
  local lanTickAt = -1000
  local lanTickN = 0
  rawset(_G, 'ProjectWZMLanPageTick', function()
    if st.tab ~= 'lan' and st.tab ~= 'join' then return end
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

  -- ============================================================ 下载（第六页）
  -- 原来是独立菜单（labdownload）；现在只是这一页里的子页，不再 RequestAddMenu。
  -- 行布局/文案/按钮全部由 buildDownloadInto 画，菜单页入口也复用同一个函数。
  local dlBox = fullscreen()
  dlBox.id = 'lab_download'
  menu:addElement(dlBox)
  local refreshDl = nil
  if type(M.buildDownloadInto) == 'function' then
    refreshDl = M.buildDownloadInto(dlBox, lab, function() if closePage then closePage() end end)
  end
  -- 进页签时刷一次状态并挂上泵的 tick；离开页签就摘掉，别的页签不再轮询 CDN dvar。
  local dlOn = false
  local dlTickAt = -1000
  local dlTickN = 0
  syncers[#syncers + 1] = function()
    local on = (st.tab == 'download') and (type(refreshDl) == 'function')
    if on == dlOn then return end
    dlOn = on
    if on then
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
    else
      rawset(_G, 'ProjectWZMDownloadTick', nil)
    end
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

  -- ============================================================ 同步
  local summary = mkLabel(basic, '', -780, 380, 1700, 48, 21, C_DIM, LUI.Alignment.Left)
  local brSyncSig = nil

  syncers[#syncers + 1] = function()
    for i = 1, #PAGE_TABS do notify('ptab_' .. PAGE_TABS[i][1], st.tab == PAGE_TABS[i][1]) end
    -- 右上角的视角快捷按钮在所有子页都跟当前值同步。
    notify('third_1', not st.third)
    notify('third_2', st.third)
    local cur = st.tab
    setVisible(mapTab, cur == 'map')
    setVisible(basic, cur == 'basic')
    setVisible(adv, cur == 'adv')
    setVisible(matchBox, cur == 'match')
    setVisible(lanTab, cur == 'lan')
    setVisible(joinBox, cur == 'join')
    setVisible(dlBox, cur == 'download')
    -- 战区内容在「基本」页里：只有「基本 + 战区模式」时才显示并刷新。
    local onBr = (cur == 'basic' and st.game == 'br')
    setVisible(brPage, onBr)
    if onBr and type(refreshBr) == 'function' then
      -- refreshBr 只读这 9 个 lab.br* 字段；同上跳过，避免每次同步都重写整页颜色。
      local bsig = tostring(lab.brMap) .. '|' .. tostring(lab.brDifficulty) .. '|' .. tostring(lab.brBotsAlly) .. '|' ..
        tostring(lab.brBotsEnemy) .. '|' .. tostring(lab.brSpawn) .. '|' .. tostring(lab.brPlane) .. '|' ..
        tostring(lab.brLootTable) .. '|' .. tostring(lab.brAirdrop) .. '|' .. tostring(lab.brCircle)
      if bsig ~= brSyncSig then brSyncSig = bsig; refreshBr() end
    end
    -- LAN/加入房间 两个页签之外不显示这些控件；切过去那一拍 syncAll 会立即刷新。
    if cur == 'lan' or cur == 'join' then refreshLan() end
    if cur ~= 'map' then return end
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

  syncers[#syncers + 1] = function()
    if st.tab ~= 'basic' then return end
    local br = (st.game == 'br')
    setVisible(brBox, br)
    setVisible(mpBox, not br)
    setVisible(gMp, not br)
    for i = 2, 4 do notify('squad_' .. i, st.squad == i) end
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

  syncers[#syncers + 1] = function()
    if st.tab ~= 'match' then return end
    for _, row in ipairs(MATCH_ROWS) do
      for k = 1, #row.vals do
        local id = row.ids and row.ids[k] or (row.key .. '_' .. k)
        notify(id, st[row.key] == row.vals[k])
      end
    end
  end

  -- 右上角视角（保留）
  mkLabel(menu, '视角', 690, -520, 84, 44, 21, C_DIM, LUI.Alignment.Left)
  button(menu, 'third_1', '第一人称', 780, -528, 146, 84, function()
    st.third = false commit() syncAll()
  end, 21)
  button(menu, 'third_2', '第三人称', 932, -528, 146, 84, function()
    st.third = true commit() syncAll()
  end, 21)

  closePage = function()
    rawset(_G, 'ProjectWZMLanPageTick', nil)
    rawset(_G, 'ProjectWZMDownloadTick', nil)
    lab.mapChoiceButton = nil
    pcall(MenuBuilder.LoadFile, 'MainMenuMobile')
    FenceGroups.MainMenuMobile = nil
    local ok = pcall(LUI.FlowManager.RequestAddMenu, 'MainMenuMobile', false, false, 0)
    if not ok then pcall(LUI.FlowManager.RequestLeaveMenuByName, 'labmodeselect', false) end
  end
  local nb = findById(menu, 'MobileBackButton')
  if nb then pcall(function() nb:registerEventHandler('button_action', function() closePage() return true end) end) end
  for _, ev in ipairs({ 'back', 'menu_back', 'ui_back', 'menu_backbutton', 'on_back' }) do
    pcall(function() menu:registerEventHandler(ev, function() closePage() return true end) end)
  end

  -- Room overlay must exist during this build so its buttons join the menu touch tree.
  -- Later-added UIElement siblings are drawn but never receive button_action (runtime).
  if type(M.buildRoom) == 'function' then
    local okRoom, roomUI = pcall(M.buildRoom, menu)
    if okRoom and roomUI then
      setVisible(roomUI, false)
      menu.__labRoomHiddenUI = roomUI
    end
  end
  commit()
  syncAll()
  return menu
end

M.build = build
-- 页面骨架给 part_*.lua 复用（自己再拼一份 mobilegmsmenu 会跟这里的清理逻辑走偏）。
M.nativeBase = nativeBase
M.viewportFit = viewportFit

-- ============================================================================
-- 设置页（同一套原生骨架）：显示 / 图像 / 细节 / 改名 / 关于
--   照老外设置页的分类走（DISPLAY / IMAGE / DETAIL），但 tab 从顶部横排
--   改成左栏竖排；他们全是分段按钮，我们也保持分段按钮，不加滑杆。
-- ============================================================================
local CFG_TABS = { { 'display', '显示' }, { 'image', '图像' }, { 'detail', '细节' },
                   { 'name', '改名' }, { 'about', '关于' } }

-- （旧版第二份设置页实现已删：这里是 lab_page 里的 buildCfg，被 part_settings.lua 的
--   M.buildCfg 完全覆盖，等于同一份菜单写了两遍。活的那份在 part_settings.lua。）

-- ============================================================================
-- 大厅：手机版入口整理 + PC 版覆盖层
--   手机版：照老外做法不重排，只藏掉组队 / 私人房 / 轮播和 tab 内容，
--           「下载」挂在模式卡（MobileGameModeSelected）上方。
--   PC 版： 另画一层（左列卡片 + 顶栏 + 开始对局），按钮全部转发到被藏起来的
--           原生控件，引擎自己的流程（本地开局 / 装备 / 设置）照旧。
-- ============================================================================
local function scanFind(root, id, depth)
  if not root then return nil end
  local maxDepth = depth or 8
  if maxDepth < 1 then return nil end
  local okId, cid = pcall(lpNodeId, root)
  if okId and cid == id then return root end
  local okCh, child = pcall(lpFirstChild, root)
  if not okCh or not child then return nil end
  return lpWalkChildren(child, 2, id, maxDepth, 200)
end
M.find = scanFind

local function pressWidget(w)
  if not w then return false end
  return (pcall(function() w:processEvent({ name = 'button_action', controller = 0, target = w }) end))
end
M.press = pressWidget

local function hubText(parent, v, x, y, w, h, size, color, align)
  local e = LUI.UIText.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, x * _1080p, (x + w) * _1080p, y * _1080p, (y + h) * _1080p)
  e:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
  e:SetFontSize(size * _1080p)
  e:SetAlignment(align or LUI.Alignment.Left)
  if e.SetVerticalAlignment and LUI.Alignment.Middle then e:SetVerticalAlignment(LUI.Alignment.Middle) end
  e:SetRGBFromInt(color or C_TXT)
  e:setText(v)
  parent:addElement(e)
  return e
end

local function hubRect(parent, x, y, w, h, color, alpha)
  local e = LUI.UIImage.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, x * _1080p, (x + w) * _1080p, y * _1080p, (y + h) * _1080p)
  e:SetRGBFromInt(color)
  e:SetAlpha(alpha or 1)
  parent:addElement(e)
  return e
end

local function hubHit(parent, id, x, y, w, h, fn)
  local e = LUI.UIButton.new()
  e.id = id
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, x * _1080p, (x + w) * _1080p, y * _1080p, (y + h) * _1080p)
  e:registerEventHandler('button_action', function()
    local ok, err = pcall(fn)
    if not ok then rawset(_G, 'ProjectWZMPageError', 'hub:' .. tostring(err)) end
    return true
  end)
  e:registerEventHandler('button_action_disable', function() pcall(fn) return true end)
  parent:addElement(e)
  return e
end

-- PC 版大厅已改为直接搬老外那套（part_pchub.lua / M.buildHubPC）。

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
    return { fill = fill, text = t, el = e }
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
      if type(om) == 'table' and om.ref == rows[idx].ref and (om.phase == 'recipe' or om.phase == 'build') then return end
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
    pcall(lpSetFillRGB, b.fill, active and C_ON or C_OFF)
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

-- ==================== part_scroll.lua ====================
-- ============================================================================
-- part_scroll.lua — touch-drag row scrolling for our own Lua pages.
-- Ported from otherwzm GFX:537-610 (tsUnits/tsInstall): the engine delivers touches to
-- LUI.UIRoot.ProcessTouchEvent; a drag beyond 32 design units cancels the touched button and
-- feeds incremental row deltas to the active viewport. Short touches stay ordinary taps.
-- ============================================================================
M._scrollAreas = M._scrollAreas or {}
M._scrollBase = M._scrollBase or setmetatable({}, { __mode = 'k' })
function M.markScrollable(e, x, y, w, h)
  if e then M._scrollBase[e] = { x = x, y = y, w = w, h = h } end
  return e
end

local function scrollUnits(x, y)
  local ok, x1, y1, x2, y2 = pcall(function() return LUI.primaryRoot:getRect() end)
  if not ok or type(x2) ~= 'number' or type(y2) ~= 'number' or y2 <= y1 then return nil end
  local sc = (y2 - y1) / 1080
  if sc <= 0 then return nil end
  local k = sc * (tonumber(UIK) or 1)
  return (x - (x1 + x2) / 2) / k, (y - (y1 + y2) / 2) / k
end

local function scrollInstall()
  local RT = rawget(_G, 'LUI') and LUI.UIRoot
  if type(RT) ~= 'table' or rawget(RT, '__labScrollInstalled') then return end
  local orig = RT.ProcessTouchEvent
  if type(orig) ~= 'function' then return end
  rawset(RT, '__labScrollInstalled', true)
  local THR = 32
  RT.ProcessTouchEvent = function(root, ev, ...)
    if type(ev) ~= 'table' then return orig(root, ev, ...) end
    local nm = ev.name
    local T = M._scrollTouch
    if nm == 'touchbegin' then
      T = nil
      local ux, uy = scrollUnits(tonumber(ev.x) or 0, tonumber(ev.y) or 0)
      if ux then
        local hit = nil
        local areas = M._scrollAreas
        for i = #areas, 1, -1 do
          local a = areas[i]
          if ux >= a.x and ux <= a.x + a.w and uy >= a.y and uy <= a.y + a.h then hit = a break end
        end
        if hit then T = { id = ev.id or 0, x = ux, y = uy, applied = 0, area = hit } end
      end
      M._scrollTouch = T
    elseif T and ev.id == T.id and (nm == 'touchmove' or nm == 'touchend') then
      local ux, uy = scrollUnits(tonumber(ev.x) or 0, tonumber(ev.y) or 0)
      if ux and not T.drag and math.abs(ux - T.x) + math.abs(uy - T.y) > THR then
        T.drag = true
        local c = {}
        for k, v in pairs(ev) do c[k] = v end
        c.name = 'touchend'; c.x = -100000; c.y = -100000
        pcall(orig, root, c, ...)
      end
      if T.drag then
        local a = T.area
        if a and ux then
          local d = T.y - uy
          local n = d >= 0 and math.floor(d / a.step + 0.35) or -math.floor(-d / a.step + 0.35)
          if n ~= T.applied then
            local dd = n - T.applied
            T.applied = n
            pcall(a.fn, dd)
          end
        end
        if nm == 'touchend' then M._scrollTouch = nil end
        return true
      end
      if nm == 'touchend' then M._scrollTouch = nil end
    end
    return orig(root, ev, ...)
  end
end

function M.registerScroll(owner, x, y, w, h, step, fn)
  scrollInstall()
  local areas = M._scrollAreas
  for i = #areas, 1, -1 do if areas[i].owner == owner then table.remove(areas, i) end end
  areas[#areas + 1] = { owner = owner, x = x, y = y + YOFF, w = w, h = h, step = step, fn = fn }
end

function M.unregisterScroll(owner)
  local areas = M._scrollAreas
  for i = #areas, 1, -1 do if areas[i].owner == owner then table.remove(areas, i) end end
  if M._scrollTouch and M._scrollTouch.area and M._scrollTouch.area.owner == owner then M._scrollTouch = nil end
end

-- Reposition one created control from its original design-coordinate box. Hidden rows are moved far below
-- the viewport as well as hidden, so an invisible button cannot remain in the hit-test path.
function M.setScrollShift(e, dy, visible)
  local b = e and M._scrollBase[e]
  if not b then return end
  local off = dy + YOFF
  pcall(e.SetAnchorsAndPosition, e, 0.5, 0.5, 0.5, 0.5, px(b.x), px(b.x + b.w), px(b.y + off), px(b.y + b.h + off))
  if visible then pcall(e.SetAlpha, e, 1) else pcall(e.SetAlpha, e, 0) end
  if e.SetVisible then pcall(e.SetVisible, e, visible and true or false) end
end

-- ==================== part_settings.lua ====================
-- ============================================================================
-- part_settings.lua —— 设置页（overlay 形态）
--   照老外 WZMAdvancedGraphics（bundle_gfx.txt:843-887）：往当前菜单挂一层全屏 UIElement，关闭只
--   RemoveFromParent。不注册菜单类型、不碰 FenceGroups（上一版做菜单页就是死在这一串上）。
--   拼进 lab_page.lua 同一 chunk（return M 之前），直接用 px/fullscreen/setVisible/C_*/TS/M。
--
--   分工（和 graphics-runtime 对齐）：
--   * 12 项注册表哈希键（engine_upscaler … reflections）只写 rendererOptions[key] + pendingSettings，
--     由 JS 后端从 settings-save 的 gfx 统一写 dvar 注册表；本文件不再探测/读回/锁灰。
--   * game_visual_quality / game_shadow_quality：16 位只是名字片段；真名用 jit.util 的 constOf
--     从 OPTIONS.MobileInit*OptionData 的字符串常量里解析（上游 gfx.txt:1181-1215），解析到才写
--     Dvar，解析不到不写（值仍存档，交给 lab_boot 的全局重放；绝不拼假名）。
--   * renderPct / tex 要 patch 引擎判定点，保留 pump 的 pendingRenderPct / pendingTextureQuality。
--   * 视野走游戏 FOVMobile 选项；主菜单/HUD/界面缩放是 Lua 侧状态（大厅/HUD/pageScale 当场读）。
-- ============================================================================

-- 左栏竖排页签；老外是顶部横排 3 个（DISPLAY/IMAGE/DETAIL），只搬分类与选项。
-- 「界面」页已取消：主菜单风格、局内 HUD、界面缩放都并入「显示」，
-- 页签固定为 显示 / 图像 / 细节 / 高级 / 键鼠 / 键位 / 改名 / 关于。
-- 另外补了「高级」（beta8 的导出日志 / 陀螺仪采样率 / 平滑 / 线程优化）、键鼠、键位、改名、关于。
local STG_TABS = { { 'display', '显示' }, { 'image', '图像' }, { 'detail', '细节' },
                   { 'adv', '高级' }, { 'kbm', '键鼠' }, { 'keys', '键位' },
                   { 'name', '改名' }, { 'about', '关于' } }
-- 键位页：候选键码 / 21 个动作 / 每个动作在 kbm.js 里的默认绑定文本。
-- 键码只写数值（gfx 只收数字）：键盘用 Android KeyEvent 公开 keycode，鼠标键用本项目私有码
-- 900/901（白名单范围 [-1,1000]），None = -1。与 src/js/kbm.js 的 KEY 表逐项一致，
-- tests/python/test_settings_kbm.py 会两边对账。
local STG_KBM_KEYS = { { 900, 'Mouse1' }, { 901, 'Mouse2' }, { 51, 'W' }, { 29, 'A' },
                       { 47, 'S' }, { 32, 'D' }, { 62, 'Space' }, { 113, 'Ctrl' },
                       { 59, 'Shift' }, { 34, 'F' }, { 35, 'G' }, { 50, 'V' },
                       { 61, 'Tab' }, { -1, 'None' } }
-- 动作顺序 = kbm.js 的 ACT（21 项）。默认文本只用于页面显示：没改过的动作仍走 kbm.js 的
-- 多键默认值，点一次才会被覆盖成单个候选键（见 kbmNext）。
local STG_KBM_ACTIONS = {
  { 'move_forward', '前进', 'W,Up' }, { 'move_back', '后退', 'S,Down' },
  { 'move_left', '左移', 'A,Left' }, { 'move_right', '右移', 'D,Right' },
  { 'fire', '开火', 'Mouse1' }, { 'aim', '瞄准', 'Mouse2' },
  { 'jump', '跳跃', 'Space' }, { 'crouch', '下蹲', 'C,Ctrl' },
  { 'sprint', '冲刺', 'Shift' }, { 'reload', '换弹', 'R' },
  { 'switch_weapon', '切换武器', 'E,1,2,WheelUp,WheelDown' },
  { 'tactical', '战术装备', 'Q,Mouse4' }, { 'lethal', '杀伤装备', 'G,Mouse5' },
  { 'melee', '近战', 'V,F,Mouse3' }, { 'menu', '菜单', 'Escape' },
  { 'map', '地图', 'Tab,M' }, { 'dpad_up', '十字键上', 'T' },
  { 'dpad_down', '十字键下', 'B' }, { 'dpad_left', '十字键左', 'Z' },
  { 'dpad_right', '十字键右', 'X' }, { 'free_mouse', '释放鼠标', 'Alt' },
}
-- 键位页 21 个动作的数值键码（None=-1）。下面这 21 行只是给 clean_base.gfx_extra() 的正则看的：
-- 桥的 GFX 白名单按 key = '...' 自动补键，gfx 只收这些数值键，labkbm 再把 keycode 反查成键名。
-- key = 'kbm_move_forward'
-- key = 'kbm_move_back'
-- key = 'kbm_move_left'
-- key = 'kbm_move_right'
-- key = 'kbm_fire'
-- key = 'kbm_aim'
-- key = 'kbm_jump'
-- key = 'kbm_crouch'
-- key = 'kbm_sprint'
-- key = 'kbm_reload'
-- key = 'kbm_switch_weapon'
-- key = 'kbm_tactical'
-- key = 'kbm_lethal'
-- key = 'kbm_melee'
-- key = 'kbm_menu'
-- key = 'kbm_map'
-- key = 'kbm_dpad_up'
-- key = 'kbm_dpad_down'
-- key = 'kbm_dpad_left'
-- key = 'kbm_dpad_right'
-- key = 'kbm_free_mouse'
-- 自定义界面缩放：5% 一步，50%~150%，默认 100%。值直接写 rendererOptions.uiScale
-- （0.5~1.5），由 pageScale() 读取；快捷六档和自定义行共用这一个键。
local STG_SCALE_MIN, STG_SCALE_MAX, STG_SCALE_STEP = 50, 150, 5
-- key/可选值/默认值照 SETTINGS_SPEC 的 Android 表。
-- key 一般小写+下划线：clean_base 的 GFX 白名单按这个正则自动补键（tools/clean_base.py:195-210）；
-- uiScale / renderPct 是历史键，已在基线白名单里，不靠正则补（正则只认小写+下划线）。
-- 数值选项只写 gfx，字符串档（hud_style / menu_style_set）另存 i_<key> 序号。
-- lock = 本版明确没有后端（显示但不可点）；note = 行下小字。
-- 行的 get 在 STG_ROWS 里定义，真名解析函数在下面才就绪：先声明局部名，避免闭包抓到全局。
local setvGameGet
local STG_ROWS = {
  display = {
    { key = 'fps_limit', label = '帧率上限', def = 120, note = '30~120；labfps 从 settings-save 的 gfx 取',
      opts = { { 30, '30' }, { 40, '40' }, { 60, '60' }, { 90, '90' }, { 120, '120' } } },
    -- Honest capability row: upstream framegen is a Vulkan present/compute pipeline, not a dvar; this release has no backend.
    { key = 'frame_gen', label = '帧生成（Vulkan 插帧）', def = 0, lock = '本版未提供：需要独立 Vulkan 补帧管线，开启无效',
      opts = { { 0, '关' }, { 1, '开（当前无后端）' } } },
    -- 视野范围直接读/写游戏自己的 FOVMobile 选项（和游戏设置里的滑杆同一个值），
    -- 所以显示的是引擎当前值，不再给「游戏默认」这种点了也回不去的假档位。
    { key = 'game_fov', label = '视野范围', def = 80, note = '和游戏设置里的视野是同一个值',
      opts = { { 60, '60' }, { 70, '70' }, { 80, '80' }, { 90, '90' }, { 100, '100' }, { 110, '110' }, { 120, '120' } },
      get = function()
        local root = rawget(_G, 'OPTIONS_DATA_GENERATED')
        local opt = type(root) == 'table' and type(root.options) == 'table' and root.options.FOVMobile or nil
        local OP = rawget(_G, 'OPTIONS')
        if not opt or type(OP) ~= 'table' then return nil end
        local ok, getter = pcall(OP.GetOptionDvarOrProfileDataGetter, opt)
        if not ok or type(getter) ~= 'function' then return nil end
        local ok2, v = pcall(getter, 0)
        if not ok2 then return nil end
        return tonumber(v) or nil
      end },
    -- 以下三项原来在「界面」页，现在合并进「显示」。
    { key = 'menu_style_set', label = '主菜单风格', def = 'mobile', alias = 'menu_style', note = '改完回大厅即生效',
      opts = { { 'pc', 'PC（触摸或手柄）' }, { 'mobile', '手机（游戏原生）' } } },
    -- 局内 HUD：主机版 = 游戏自带的主机 HUD（LUI.MPHUD）。实现在 lab_boot 的 LabHud 模块里
    -- （包 HudManager.CreateHud + BR 排版，老外 gfx.lua:2679-2756 原文）。
    -- 存档只认数字：hudConsole=1/0；字符串档按 i_<key> 序号或这一行自己的 get 回答。
    { key = 'hud_style', label = '局内 HUD', def = 'mobile', note = '主机版 = 游戏自带的主机 HUD（MW2），进图后生效',
      opts = { { 'console', '主机版（MW2）' }, { 'mobile', '手游版（触摸）' } },
      get = function() return (tonumber(rawget(_G, 'ProjectWZMHudConsole')) == 1) and 'console' or 'mobile' end },
    -- 界面缩放：pageScale() 读 rendererOptions.uiScale，只作用「本地对局 / 设置」这两页的排版，
    -- 游戏内 UI 不缩放。这里沿用 beta8 的六档快捷值（老存档里的 84/88/92/96 也能对上）；
    -- 连续调节在下一行「自定义界面缩放」，两行共用同一个键，点哪边都会同步显示。
    { key = 'uiScale', label = '界面缩放', def = 1, note = '只缩放本改造包的页面；平板自动适配到屏幕内；重开本页生效',
      opts = { { 0.8, '80%' }, { 0.84, '84%' }, { 0.88, '88%' }, { 0.92, '92%' }, { 0.96, '96%' }, { 1, '100%' } } },
    -- 自定义界面缩放：不是分段档，右侧是自绘的「－ 数值 ＋」三按钮（setvScaleRow）。
    -- 5% 一步、50%~150%，写同一个 gfx.uiScale；点中间数字恢复 100%。
    { key = 'uiScale', label = '自定义界面缩放', def = 1, scale = true,
      note = '－/＋ 以 5% 步进（50%~150%）；平板自动限到不溢出；点中间数字恢复 100%' },
  },
  image = {
    { key = 'engine_upscaler', label = '引擎超分', def = -1, opts = { { -1, '游戏默认' }, { 0, '关' }, { 2, 'CAS 锐化' }, { 3, 'FSR 1' }, { 4, 'FSR 2' } } },
    { key = 'upscale_quality', label = '超分质量', def = -1, opts = { { -1, '游戏默认' }, { 0, '极佳性能' }, { 1, '性能' }, { 2, '均衡' }, { 3, '质量' }, { 4, '极致质量' }, { 6, '原生' } } },
    { key = 'aa_mode', label = '抗锯齿', def = -1, opts = { { -1, '游戏默认' }, { 0, '关' }, { 1, 'SMAA 1X' }, { 2, 'SMAA T2X' }, { 3, '电影级 SMAA T2X' } } },
    { key = 'smaa_quality', label = 'SMAA 质量', def = -1, opts = { { -1, '游戏默认' }, { 0, '极低' }, { 1, '低' } } },
    { key = 'colorblind', label = '色盲滤镜', def = -1, opts = { { -1, '关' }, { 1, '红色盲' }, { 2, '绿色盲' }, { 3, '蓝色盲' } } },
    -- beta8 的「渲染倍率」：50% 是引擎默认，100% 是原生分辨率。
    -- 写 gfx.renderPct + 排 pendingRenderPct：labApplyRenderPct 要调引擎函数（预设/rebuildSwapchain），
    -- 注册表后端（Frida 线程）不做这种调用，仍走泵的 'render-pct:'。
    { key = 'renderPct', label = '渲染倍率', def = 50, note = '50% 是引擎默认；越高越清晰，也越吃 GPU',
      opts = { { 50, '默认 50%' }, { 60, '60%' }, { 70, '70%' }, { 80, '80%' }, { 90, '90%' }, { 100, '原生 100%' } },
      apply = function(v)
        local lb = rawget(_G, 'ProjectWZMLocalCustomization')
        if type(lb) == 'table' then lb.pendingRenderPct = v end
      end },
  },
  -- 高级页：beta8 就有的四项。取值/行为与 beta8 页一致（hz 100~800、平滑 关/开、线程 关/开、导出日志）。
  -- 三个开关的落点和 beta8 相同：写运行时全局 + 泵标记，由 lab_boot 泵统一发出去。
  adv = {
    { key = 'hz', label = '陀螺仪采样率', def = 200, note = '越高越跟手，也越耗电',
      opts = { { 100, '100Hz' }, { 200, '200Hz' }, { 400, '400Hz' }, { 800, '800Hz' } },
      apply = function(v)
        local lb = rawget(_G, 'ProjectWZMLocalCustomization')
        rawset(_G, 'ProjectWZMSensorHz', v)
        if type(lb) == 'table' then lb.pendingSensorHz = v end
      end,
      get = function()
        return tonumber(rawget(_G, 'ProjectWZMSensorHz')) or 200
      end },
    { key = 'smooth', label = '陀螺仪平滑', def = 1, opts = { { 1, '开' }, { 0, '关' } },
      apply = function(v)
        local lb = rawget(_G, 'ProjectWZMLocalCustomization')
        rawset(_G, 'ProjectWZMGyroSmooth', v)
        if type(lb) == 'table' then lb.pendingGyro = true end
      end,
      get = function()
        local v = tonumber(rawget(_G, 'ProjectWZMGyroSmooth'))
        if v == nil then v = 1 end
        return v
      end },
    { key = 'thread', label = '线程优化', def = 0, note = '立即生效：帧线程提优先级，调度异常时自适应性能核；后台下沉下次启动生效',
      opts = { { 0, '关' }, { 1, '开' } },
      apply = function(v)
        local lb = rawget(_G, 'ProjectWZMLocalCustomization')
        rawset(_G, 'ProjectWZMLabThreadSetting', v)
        if type(lb) == 'table' then lb.threadOpt = v end
      end,
      get = function()
        local v = rawget(_G, 'ProjectWZMLabThreadSetting')
        return (tonumber(v) or 0) == 1 and 1 or 0
      end },
    { key = 'hit_sound', label = 'COD20 命中音效', def = 1, note = '默认开；关闭即恢复原版命中/击杀音效',
      opts = { { 0, '关' }, { 1, '开' } } },
  },
  -- 键鼠页：4 项全部只写 gfx 数值 + pendingSettings，由 labgfx 的 kbmSync 交给 labkbm
  -- （keyboard_mouse=1 才 install；默认关）。本页不调用任何原生接口。
  kbm = {
    { key = 'keyboard_mouse', label = '启用键鼠', def = 0, note = '默认关；改完回大厅再进对局才会生效',
      opts = { { 0, '关' }, { 1, '开' } } },
    -- 灵敏度 / 瞄准倍率是自绘的「－ 数值 ＋」行（num），0.1 一步。
    { key = 'mouse_sensitivity', label = '鼠标灵敏度', def = 1,
      num = { min = 0.2, max = 3.0, step = 0.1, fmt = '%.1f' },
      note = '0.2~3.0，0.1 一步；点中间数字恢复 1.0' },
    { key = 'mouse_ads_scale', label = '瞄准倍率', def = 0.6,
      num = { min = 0.2, max = 1.5, step = 0.1, fmt = '%.1f' },
      note = '开镜视角的鼠标倍率（0.2~1.5）' },
    { key = 'invert_y', label = '反转 Y 轴', def = 0, opts = { { 0, '关' }, { 1, '开' } } },
  },
  detail = {
    -- 游戏自己的 RENDER PRESET：16 位只是名字片段，真名从
    -- OPTIONS.MobileInitMobileVisualQualityOptionData 的字符串常量里解析；解析不到不写引擎。
    { key = 'game_visual_quality', label = '渲染预设', def = -1,
      game = { init = 'MobileInitMobileVisualQualityOptionData', hex = '7cd753216ba4e393' },
      get = function()
        return setvGameGet and setvGameGet('game_visual_quality', 'MobileInitMobileVisualQualityOptionData', '7cd753216ba4e393') or nil
      end,
      opts = { { -1, '游戏默认' }, { 0, '顶级' }, { 1, '极高' }, { 2, '高' }, { 3, '中' }, { 4, '低' }, { 5, '极低' } } },
    -- 贴图质量：1 低 / 2 中 / 3 高（3 = 引擎默认）。写 gfx.tex + 排 pendingTextureQuality
    -- （setTextureQuality 要 patch 引擎判定点并写偏好文件，注册表后端不做）；choice = 3 - tex。
    { key = 'tex', label = '贴图质量', def = 3, note = '低档省显存；立即生效',
      opts = { { 1, '低' }, { 2, '中' }, { 3, '高' } },
      apply = function(v)
        local lb = rawget(_G, 'ProjectWZMLocalCustomization')
        if type(lb) == 'table' then lb.pendingTextureQuality = 3 - (tonumber(v) or 3) end
      end },
    -- 上游 DETAIL 的 SHADOW QUALITY（-1 游戏默认 / 0 低 / 1 中 / 2 高）：d13c… 只是名字片段，
    -- 真名从 OPTIONS.MobileInitMobileShadowQualityOptionData 的字符串常量里解析；解析不到不写引擎。
    { key = 'game_shadow_quality', label = '游戏阴影质量', def = -1,
      game = { init = 'MobileInitMobileShadowQualityOptionData', hex = 'd13c379878f78cae' },
      get = function()
        return setvGameGet and setvGameGet('game_shadow_quality', 'MobileInitMobileShadowQualityOptionData', 'd13c379878f78cae') or nil
      end,
      opts = { { -1, '游戏默认' }, { 0, '低' }, { 1, '中' }, { 2, '高' } } },
    -- Existing startup backend consumes gfx.map_detail_dl in boot_equip (Prefetch mainHub); no fake immediate effect.
    { key = 'map_detail_dl', label = '高清串流预取', def = 1, note = '启动时预取高清细节；与启动页资源设置共用，重启生效',
      opts = { { 1, '开' }, { 0, '关' } } },
    { key = 'shader_quality', label = '着色器质量', def = -1, note = '重启后生效',
      opts = { { -1, '默认' }, { 2, '低' }, { 1, '中' }, { 0, '原生' } } },
    { key = 'lighting', label = '细节等级', def = -1, opts = { { -1, '游戏默认' }, { 4, '普通' }, { 5, '高' }, { 6, '超高' }, { 7, '极致' } } },
    { key = 'shadow_cascades', label = '阴影级联', def = -1, opts = { { -1, '游戏默认' }, { 0, '1' }, { 1, '1-2' }, { 2, '2-3' } } },
    { key = 'texture_filter', label = '纹理过滤', def = -1, opts = { { -1, '游戏默认' }, { 1, '双线性' }, { 2, '2X' }, { 3, '4X' }, { 4, '8X' }, { 5, '16X' } } },
    { key = 'ao_mode', label = '环境光遮蔽', def = -1, opts = { { -1, '游戏默认' }, { 0, '关' }, { 1, 'GTAO' }, { 2, 'MDAO' }, { 3, 'GTAO + MDAO' } } },
    { key = 'ao_quality', label = '环境光质量', def = -1, opts = { { -1, '游戏默认' }, { 0, '低' }, { 1, '中' }, { 2, '高' }, { 3, '极致' } } },
    { key = 'reflections', label = '表面反射', def = -1, opts = { { -1, '游戏默认' }, { 0, '关' }, { 1, '深度' }, { 2, '深度 + SSR' } } },
  },
}

local setvOv, setvAttached, setvPaint   -- 当前 overlay / 是否已挂上 / 按钮引用缓存
local setvStepTexts                      -- 数值行（－ 数值 ＋）的中间数字元素
-- 打开和关闭都延后一拍：button_action 的调用栈里同步改 UI 树会踩到重建中的节点。
local function setvDefer(fn)
  if type(LUI.timer) == 'function' then pcall(LUI.timer, 0.01, fn) else pcall(fn) end
end
-- 关：退出这一层菜单页，让引擎自己把大厅恢复出来。
-- 只 RemoveFromParent 会把页面从树上摘掉、但菜单还压在栈顶 —— 表现就是「只剩人物的空大厅」。
-- 也不 LoadFile 重建大厅：重来一遍会把玩家正在用的大厅拆掉。
local function setvClose()
  local ov = setvOv
  if not ov then return end
  setvOv, setvAttached, setvPaint = nil, false, {}
  if type(M.unregisterScroll) == 'function' then M.unregisterScroll('labsettings') end
  -- 出栈 + 立刻把大厅建回来：只出栈会让大厅等引擎的重新显示动画（中间那段空页面）。
  -- 这条和本地对局页 closePage() 完全一样，是这套骨架里验证过「点了就回大厅」的写法。
  setvDefer(function()
    pcall(LUI.FlowManager.RequestLeaveMenu, ov)
    FenceGroups.MainMenuMobile = nil
    pcall(MenuBuilder.LoadFile, 'MainMenuMobile')
    pcall(LUI.FlowManager.RequestAddMenu, 'MainMenuMobile', false, false, 0)
  end)
end
M.closeSettingsOverlay = setvClose
-- 高级选项是 nativeBase 的 mobilegmsmenu 页面，和本地对局页共用同一个内容区偏移 YOFF=72；
-- 不加会把第一行和页签顶到原生 MenuTitle/返回按钮上（2026-12-20 用户实测）。
local function setvRect(parent, x, y, w, h, color, alpha)
  local e = LUI.UIImage.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
  e:SetRGBFromInt(color)
  e:SetAlpha(alpha or 1)
  parent:addElement(e)
  return e
end
local function setvText(parent, v, x, y, w, h, size, color, align, noYoff)
  local e = LUI.UIText.new()
  local yy = noYoff and y or (y + YOFF)
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(yy), px(yy + h))
  e:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
  e:SetFontSize(px((size or 21) * TS))
  e:SetAlignment(align or LUI.Alignment.Center)
  if e.SetVerticalAlignment and LUI.Alignment.Middle then e:SetVerticalAlignment(LUI.Alignment.Middle) end
  e:SetRGBFromInt(color or C_TXT)
  e:setText(v)
  parent:addElement(e)
  if not noYoff and type(M.markScrollable) == 'function' then M.markScrollable(e, x, y, w, h) end
  return e
end
-- 全页只有分段按钮这一种控件（老外如此）：选中金底深字，未选深灰底白字。回调必须 pcall ——
-- UI 事件里抛错会打断引擎输入泵；错误记进 ProjectWZMPageError 留证据。
local function setvBtn(parent, id, label, x, y, w, h, fn, size, locked, voff)
  local e = LUI.UIButton.new()
  e.id = id
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
  local fill = LUI.UIImage.new()
  fill:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  fill:SetRGBFromInt(C_OFF)
  if locked then fill:SetAlpha(0.55) end
  e:addElement(fill)
  -- setvText 现在用 SetVerticalAlignment(Middle) 真正按控件矩形居中，不再依赖固定像素下移。
  local t = setvText(e, label, -w / 2, -h / 2 + (voff or 0), w, h, size, locked and C_HINT or C_TXT, nil, true)
  if fn then
    e:registerEventHandler('button_action', function()
      local ok, err = pcall(fn)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'settings:' .. tostring(err)) end
      return true
    end)
  end
  parent:addElement(e)
  setvPaint[id] = { fill = fill, txt = t, locked = locked and true or false }
  if type(M.markScrollable) == 'function' then M.markScrollable(e, x, y, w, h) end
  return e
end
-- 元素可能已被引擎回收（菜单重建过），所以和 lab_page 一样走 pcall。
-- 上次画过的状态记在 p.on：页签切换/同键多行同步只对真正变色的按钮发 SetRGBFromInt。
local function setvPaintBtn(id, on)
  local p = setvPaint[id]
  if not p or p.on == on then return end
  p.on = on
  local ok = pcall(p.fill.SetRGBFromInt, p.fill, on and C_ON or C_OFF)
  if ok then pcall(p.txt.SetRGBFromInt, p.txt, on and C_TXT_ON or (p.locked and C_HINT or C_TXT)) end
end
-- 老外的同值判断：数字按容差，字符串按字面。
local function setvSame(a, b)
  if a == b then return true end
  if type(a) == 'number' or type(b) == 'number' then
    return math.abs((tonumber(a) or -1) - (tonumber(b) or -2)) < 0.001
  end
  return tostring(a) == tostring(b)
end
-- 游戏自带画质项（RENDER PRESET / SHADOW QUALITY）的真名发现与应用。
-- 上游 gfx.txt:1181-1215 用 jit.util 的 funcinfo/funck 从游戏自己的设置函数字符串常量里
-- 找含十六进制片段的完整 "#x..." 名字。16 位片段只是名字的一部分，**绝不能自己拼 '#x'+16 位**
-- （那会写到一个不存在的名字上，是第一轮的根因）。
local setvJitUtil
local function setvJit()
  if setvJitUtil ~= nil then return setvJitUtil or nil end
  local ok, ju = pcall(require, 'jit.util')
  setvJitUtil = (ok and type(ju) == 'table') and ju or false
  return setvJitUtil or nil
end
local function setvConstOf(fn, hex)
  local ju = setvJit()
  if not ju or type(fn) ~= 'function' then return nil end
  local ok, info = pcall(ju.funcinfo, fn)
  if not ok or type(info) ~= 'table' then return nil end
  for i = 1, (info.gcconsts or 0) do
    local ok2, k = pcall(ju.funck, fn, -i)
    if ok2 and type(k) == 'string' and k:find(hex, 1, true) then return k end
  end
  return nil
end
local setvGameNameCache = {}
local function setvGameName(initName, hex)
  local byHex = setvGameNameCache[initName]
  local hit = byHex and byHex[hex]
  if hit ~= nil then return hit or nil end
  local OP = rawget(_G, 'OPTIONS')
  local fn = type(OP) == 'table' and OP[initName] or nil
  -- OPTIONS 还没就绪时不缓存失败：等下一拍/下一次调用再解析。
  if type(fn) ~= 'function' then return nil end
  local name = setvConstOf(fn, hex)
  if not byHex then byHex = {} setvGameNameCache[initName] = byHex end
  byHex[hex] = name or false
  return name
end
-- Dvar set/get 的键哈希随 build 变；只传解析出来的完整名字，不做任何拼接。
local setvDsetFn, setvDgetFn
local function setvDvarApi(which)
  local cached
  if which == 'set' then cached = setvDsetFn else cached = setvDgetFn end
  if cached then return cached end
  local pats = (which == 'set') and { '2414681ecab880f' } or { '9e5be3b4bba4e0e', '0622eaab59aa27e9b' }
  -- 先按 pats 的优先级找（9e5be3b4… 是本项目 lab_boot 已在用的 getter），再退回上游的 0622…。
  for i = 1, #pats do
    for k, f in pairs(rawget(_G, 'Dvar') or {}) do
      local s = tostring(k)
      if s:find(pats[i], 1, true) then
        if which == 'set' then setvDsetFn = f else setvDgetFn = f end
        return f
      end
    end
  end
  return nil
end
local function setvDset(name, v)
  local f = setvDvarApi('set')
  if type(f) == 'function' then pcall(f, name, v) end
end
local function setvDget(name)
  local f = setvDvarApi('get')
  if type(f) ~= 'function' then return nil end
  local ok, v = pcall(f, name)
  if not ok then return nil end
  return v
end
-- 行的当前值：用户选了 -1 时保持“游戏默认”档高亮；选了 >=0 才去读引擎真实值，
-- 写不进去（被夹值/真名解析失败）时界面跟着引擎值走，不假装已生效。
function setvGameGet(key, initName, hex)
  local lb = rawget(_G, 'ProjectWZMLocalCustomization')
  local g = type(lb) == 'table' and lb.rendererOptions
  local v = type(g) == 'table' and tonumber(g[key]) or nil
  if v == nil or v < 0 then return nil end
  local name = setvGameName(initName, hex)
  if not name then return nil end
  return setvDget(name)
end
-- 上游 G.unlock：视觉质量的设备档位下限不放开，手机 profile 会把枚举钉在 Very Low。
-- 只做一次；只写 constOf 解析出的真名，解析不到就跳过（不猜）。
local setvVqUnlocked = false
local function setvUnlockVq()
  if setvVqUnlocked then return end
  local OP = rawget(_G, 'OPTIONS')
  local root = rawget(_G, 'OPTIONS_DATA_GENERATED')
  local O = type(root) == 'table' and type(root.options) == 'table' and root.options or nil
  local init = type(OP) == 'table' and OP.MobileInitMobileVisualQualityOptionData or nil
  if not O or type(O.MobileVisualQuality) ~= 'table' or type(init) ~= 'function' then return end
  local minName = setvConstOf(init, '2e6ee1c811731c3b')
  if not minName then return end   -- 解析不到就下次再试，不把 vqMin 标成已做
  setvDset(minName, 0)
  local ok, t = pcall(init, 0)
  if ok and type(t) == 'table' then
    for k, v in pairs(t) do if type(v) == 'function' then O.MobileVisualQuality[k] = v end end
  end
  setvVqUnlocked = true
end
-- 视野走游戏自己的 FOVMobile 选项（和设置页滑杆同一个值）：wrapper 的第一个 upvalue 才是
-- 真 setter，形状对不上就放弃（官方 API 随 build 变）。返回是否真的写成功。
local function setvFov(v)
  local root = rawget(_G, 'OPTIONS_DATA_GENERATED')
  local opt = type(root) == 'table' and type(root.options) == 'table' and root.options.FOVMobile or nil
  local OP = rawget(_G, 'OPTIONS')
  if not opt or type(OP) ~= 'table' then return false end
  local ok, setter = pcall(OP.GetOptionDvarOrProfileDataSetter, opt)
  if not ok or type(setter) ~= 'function' then return false end
  local ok2, _, raw = pcall(debug.getupvalue, setter, 1)
  if not (ok2 and type(raw) == 'function') then return false end
  if not pcall(raw, opt, 0, v) then return false end
  -- 写后读回：setter 不报错也不等于真的接受了这个值。
  local okG, getter = pcall(OP.GetOptionDvarOrProfileDataGetter, opt)
  if okG and type(getter) == 'function' then
    local okR, cur = pcall(getter, 0)
    if okR then return setvSame(cur, v) end
  end
  return true
end
-- ============================================================================
-- 游戏自带画质项的唯一应用入口：页面点选和 lab_boot 的全局重放都调这一个。
--   gfx[key] 是数值：>=0 写真值；<0 恢复第一次覆盖前抓到的原值；缺键 = 不动。
--   原值持久化在 rendererOptions 的额外数值键 <key>_original（-1 = 已恢复/无原值），
--   这样 UI VM 重建（页面模块 local 被清空）后仍能从存档恢复，不会把已覆盖的值当原值。
--   setter 失败/夹值：不把请求值记成已成功；gfx 回写引擎实际值（同一拍 pendingSettings）。
--   game_fov：走游戏 FOVMobile 的 getter/setter（不猜 Dvar 名字），状态里写明成败。
--   只写 constOf 解析出的完整 "#x..." 名字；解析不到返回 "no-name:..."，不写引擎。
-- ============================================================================
-- 下面两条是给 clean_base.gfx_extra() 的正则用的（它按 key = '...' 自动补 GFX 白名单）；
-- 原值键不是 UI 行，但必须进白名单才会被 local-settings.json 持久化：
-- key = 'game_visual_quality_original'
-- key = 'game_shadow_quality_original'
local setvGameKeys = {
  { key = 'game_visual_quality', init = 'MobileInitMobileVisualQualityOptionData', hex = '7cd753216ba4e393', unlock = true },
  { key = 'game_shadow_quality', init = 'MobileInitMobileShadowQualityOptionData', hex = 'd13c379878f78cae' },
}
local setvGameOrig = {}
local function setvOrigK(key) return key .. '_original' end
local function setvDirty()
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  if type(lab) == 'table' then lab.pendingSettings = true end
end
-- 写 gfx（当前调用方持有的表）并镜像到 lab.rendererOptions，保证 pendingSettings 序列化的是它。
local function setvGfxSet(gfx, k, v)
  local changed = false
  if type(gfx) == 'table' and gfx[k] ~= v then gfx[k] = v; changed = true end
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  local ro = type(lab) == 'table' and lab.rendererOptions
  if type(ro) == 'table' and ro ~= gfx and ro[k] ~= v then ro[k] = v; changed = true end
  if changed then setvDirty() end
end
-- 原值读取顺序：内存（本 VM 最新）-> 传入 gfx -> rendererOptions -> ProjectWZMSavedGfx。
-- 某张表里有这个键（哪怕 -1）就以它为准，不再往更旧的来源回退。
local function setvOrigGet(key, gfx)
  local v = setvGameOrig[key]
  if v ~= nil then return v end
  local k = setvOrigK(key)
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  local ro = type(lab) == 'table' and lab.rendererOptions
  local saved = rawget(_G, 'ProjectWZMSavedGfx')
  local src, has = nil, false
  if type(gfx) == 'table' and gfx[k] ~= nil then src = gfx
  elseif type(ro) == 'table' and ro[k] ~= nil then src = ro
  elseif type(saved) == 'table' and saved[k] ~= nil then src = saved end
  if src then
    local cand = tonumber(src[k])
    if cand ~= nil and cand >= 0 then
      setvGameOrig[key] = cand
      return cand
    end
  end
  return nil
end
-- 新页面模块加载时（UI VM 重建）从存档恢复原值；-1 表示已恢复/无原值，不再回退到更旧来源。
local function setvSeedOrig()
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  local ro = type(lab) == 'table' and lab.rendererOptions
  local saved = rawget(_G, 'ProjectWZMSavedGfx')
  for i = 1, #setvGameKeys do
    local k = setvGameKeys[i].key
    if setvGameOrig[k] == nil then
      local v
      local fromRenderer = type(ro) == 'table' and ro[setvOrigK(k)] ~= nil
      if fromRenderer then v = tonumber(ro[setvOrigK(k)])
      elseif type(saved) == 'table' then v = tonumber(saved[setvOrigK(k)]) end
      if v ~= nil and v >= 0 then setvGameOrig[k] = v end
    end
  end
end
setvSeedOrig()
local function setvApplyGameSettings(gfx)
  if type(gfx) ~= 'table' then return 'no-gfx' end
  setvSeedOrig()
  local out = {}
  for i = 1, #setvGameKeys do
    local g = setvGameKeys[i]
    local want = tonumber(gfx[g.key])
    if want ~= nil then
      local name = setvGameName(g.init, g.hex)
      if not name then
        out[#out+1] = 'no-name:' .. g.key
      else
        local cur = setvDget(name)
        if cur == nil then
          out[#out+1] = 'no-get:' .. g.key
        elseif want >= 0 then
          if g.unlock then setvUnlockVq() end
          if setvOrigGet(g.key, gfx) == nil then
            -- 第一次覆盖：抓当前基准，和这次写入同一个 pendingSettings 落盘。
            setvGameOrig[g.key] = cur
            setvGfxSet(gfx, setvOrigK(g.key), cur)
          end
          setvDset(name, want)
          local got = setvDget(name)
          if got ~= nil and setvSame(got, want) then
            setvGfxSet(gfx, g.key, want)
            out[#out+1] = g.key .. '=' .. tostring(want)
          else
            -- setter 失败 / 被引擎夹值：不把 want 记成已生效，gfx 回写实际值。
            local actual = got ~= nil and tonumber(got) or cur
            if actual ~= nil then setvGfxSet(gfx, g.key, actual) end
            out[#out+1] = g.key .. '=fail(' .. tostring(want) .. '->' .. tostring(got) .. ')'
          end
        else
          local orig = setvOrigGet(g.key, gfx)
          if orig == nil then
            setvGfxSet(gfx, g.key, -1)
            setvGfxSet(gfx, setvOrigK(g.key), -1)
            out[#out+1] = g.key .. '=default(no-override)'
          else
            setvDset(name, orig)
            local got = setvDget(name)
            if got ~= nil and setvSame(got, orig) then
              setvGfxSet(gfx, g.key, -1)
              setvGfxSet(gfx, setvOrigK(g.key), -1)  -- sentinel：已恢复，无原值
              setvGameOrig[g.key] = nil
              out[#out+1] = g.key .. '=restore(' .. tostring(orig) .. ')'
            else
              setvGfxSet(gfx, g.key, -1)
              out[#out+1] = g.key .. '=restore-fail(' .. tostring(orig) .. '->' .. tostring(got) .. ')'
            end
          end
        end
      end
    end
  end
  -- 视野：缺键不动；<60（含旧存档的 -1）= 不覆盖；其余走 setvFov 并如实返回状态。
  local fov = tonumber(gfx.game_fov)
  if fov ~= nil then
    if fov < 60 then
      out[#out+1] = 'game_fov=skip(' .. tostring(fov) .. ')'
    elseif setvFov(fov) then
      setvGfxSet(gfx, 'game_fov', fov)
      out[#out+1] = 'game_fov=' .. tostring(fov)
    else
      -- 保留用户选择（lab_boot 下次重放会再试），但状态如实返回失败，不冒充已生效。
      out[#out+1] = 'game_fov=fail(' .. tostring(fov) .. ')'
    end
  end
  return #out > 0 and table.concat(out, ';') or 'no-key'
end
M.applyGameSettings = setvApplyGameSettings
rawset(_G, 'ProjectWZMApplyGameSettings', setvApplyGameSettings)
function M.buildSettingsInto(ov)
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  if type(lab) ~= 'table' or not ov then return nil end
  pageScale()
  local gfx = lab.rendererOptions or rawget(_G, 'ProjectWZMRendererOptions') or {}
  lab.rendererOptions = gfx
  setvPaint = {}
  local st = { name = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or 'NextUser') }
  if st.name == '' then st.name = 'NextUser' end
  ov.id = 'labsettings'
  -- 与本地对局同一个原生页骨架：标题由 mobilegmsmenu 的原生 MenuTitle 显示（buildCfg 传「高级选项」），
  -- 左栏 252 宽 + 右侧主卡，不再自己叠整屏遮罩和大标题。
  setvRect(ov, -1080, -445, 252, 875, C_PANEL, 0.9)
  setvRect(ov, -804, -445, 1884, 875, C_PANEL, 0.9)
  local containers, setvScaleTexts = {}, {}
  local rowsByKey, tabRows, rowSeen, rowOptIds, rowIKey = {}, {}, {}, {}, {}
  local rowMade, scrollTop, scrollBars = {}, {}, {}
  local SCROLL_STEP, SCROLL_VIS = 104, 7
  setvStepTexts = {}
  for i = 1, #STG_TABS do
    local c = fullscreen()
    c.id = 'setv_page_' .. STG_TABS[i][1]
    ov:addElement(c)
    containers[STG_TABS[i][1]] = c
  end

  -- 当前值：rendererOptions -> 字符串档序号 -> 默认值。
  local function setvVal(row)
    -- 自定义缩放的持久化真源是 ui_scale_pct：桥的 GFX 白名单把 uiScale 钉在 0.5~1，
    -- 100% 以上的值会被丢；百分比键是整数，重启用它还原，旧存档仍回落到 uiScale。
    if row.key == 'uiScale' then
      local pct = tonumber(gfx.ui_scale_pct)
      if pct ~= nil then return pct / 100 end
    end
    -- row.get：当前值的真源不在 gfx 里（陀螺仪/线程的权威是运行时全局），交给行自己回答。
    if type(row.get) == 'function' then
      local ok, g = pcall(row.get)
      if ok and g ~= nil then return g end
    end
    local v = gfx[row.key]
    if v == nil then
      local idx = gfx[rowIKey[row]]
      if type(idx) == 'number' and row.opts and row.opts[idx] then v = row.opts[idx][1] end
    end
    if v == nil then v = row.def end
    return v
  end
  -- 自定义缩放行显示四舍五入后的百分比；旧存档的 84/88/92/96 也能正确显示。
  local function setvPct(v)
    local pct = math.floor((tonumber(v) or 1) * 100 + 0.5)
    if pct < STG_SCALE_MIN then pct = STG_SCALE_MIN elseif pct > STG_SCALE_MAX then pct = STG_SCALE_MAX end
    return pct
  end
  -- 数值行（0.1 步进）：先夹到 [min,max]，再按 step 取整到 3 位小数，避免浮点累积。
  local function setvStepVal(row, raw)
    local n = row.num
    local v = tonumber(raw)
    if v == nil then v = row.def end
    local vv = n.min + math.floor((v - n.min) / n.step + 0.5) * n.step
    if vv < n.min then vv = n.min elseif vv > n.max then vv = n.max end
    return math.floor(vv * 1000 + 0.5) / 1000
  end
  local function setvStepText(row, raw)
    return string.format(row.num.fmt or '%.1f', setvStepVal(row, raw))
  end
  local function setvPaintRow(row)
    if row.scale then
      local t = setvScaleTexts[row]
      if not t then return end
      local pct = setvPct(gfx[row.key])
      if rowSeen[row] == pct then return end
      rowSeen[row] = pct
      t:setText(tostring(pct) .. '%')
      return
    end
    if row.num then
      local t = setvStepTexts[row]
      if not t then return end
      local txt = setvStepText(row, gfx[row.key])
      if rowSeen[row] == txt then return end
      rowSeen[row] = txt
      pcall(t.setText, t, txt)
      return
    end
    local cur = setvVal(row)
    -- 值没变就整行跳过；变了的行也只让 setvPaintBtn 对真正换色的按钮发 Set*.
    if rowSeen[row] ~= nil and setvSame(rowSeen[row], cur) then return end
    rowSeen[row] = cur
    local ids = rowOptIds[row]
    for j = 1, #row.opts do
      setvPaintBtn(ids[j], setvSame(cur, row.opts[j][1]))
    end
  end
  -- 同一个键可能有两行（界面缩放的六档快捷值 + 自定义行），点任一行都要同步另一行。
  local function setvPaintKey(key)
    local rs = rowsByKey[key]
    if rs then for i = 1, #rs do setvPaintRow(rs[i]) end end
  end
  local function setvApply(row, value)
    -- 唯一真源：rendererOptions[key]（+ i_<key> 序号，字符串档用）。置 pendingSettings 后，
    -- 泵把整份 gfx 交给 harness：12 项注册表键由 graphics-runtime 消费；game_* / renderPct /
    -- tex / FOV 在下面按各自已对齐的通道即时应用。
    gfx[row.key] = value
    if row.key == 'uiScale' then gfx.ui_scale_pct = math.floor((tonumber(value) or 1) * 100 + 0.5) end
    if row.alias then gfx[row.alias] = value end
    if row.opts then
      local ik = rowIKey[row]
      for j = 1, #row.opts do
        if setvSame(row.opts[j][1], value) then gfx[ik] = j break end
      end
    end
    lab.pendingSettings = true
    -- 必须由本页当场生效的四类（注册表后端不消费它们）：
    -- 字符串档（大厅/HUD 每拍读）、视野（游戏接口）、game_*（Dvar 名字）、renderPct/tex（泵标记）。
    if row.key == 'hud_style' then
      -- 局内 HUD 的开关是全局 ProjectWZMHudConsole（LabHud 每拍读一次）。
      rawset(_G, 'ProjectWZMHudConsole', (tostring(value) == 'console') and 1 or 0)
    elseif row.alias == 'menu_style' then
      -- 大厅每帧读 lab.uiStyle 分两套排版；字符串档写不进 JSON，必须当场同步。
      lab.uiStyle = (tostring(value) == 'pc') and 'pc' or 'mobile'
      gfx.pcMenu = (lab.uiStyle == 'pc') and 1 or 0
    elseif row.key == 'game_fov' or row.game then
      -- 单一入口：game_* 与视野都由它写（真名解析 / -1 恢复 / FOV 读回都在里面），
      -- 页面与 lab_boot 的全局重放共用，不各写一遍。
      local apply = rawget(_G, 'ProjectWZMApplyGameSettings')
      if type(apply) == 'function' then
        local ok, err = pcall(apply, gfx)
        if not ok then rawset(_G, 'ProjectWZMPageError', 'settings-game:' .. tostring(err)) end
      end
    end
    -- 高级页的陀螺仪 / 线程仍走 lab_boot 的泵标记（不是 graphics-runtime 的范围）。
    if type(row.apply) == 'function' then
      local ok, err = pcall(row.apply, value)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'settings-apply:' .. tostring(err)) end
    end
    setvPaintKey(row.key)
    return row
  end
  -- 行高：默认 84/76（beta8 手感）；10 行以上按行数压缩，保证最后一行和注释都留在面板内。
  -- 显示页并入「界面」后 7 行（84/76，末行下沿 y=188），离页脚 y=392 还有余量；
  -- 细节页 10 行（76/66）；以后加行会自动再压，不低于 56px（上游 21 行的页签压到 37px，
  -- 56px 在 1080p 基准下仍能稳定点中）。
  -- Fixed generous metrics. Pages with more than seven rows scroll in whole rows instead of shrinking targets.
  local function setvMetrics(_)
    return SCROLL_STEP, 92, 47, 18
  end
  -- 一行 = 左边选项名（+行下小字）+ 右边一整条分段按钮。
  local function setvRow(parent, row, y, bh, noteY, noteSize)
    local locked = row.lock ~= nil
    local made = {}
    local function add(e) made[#made + 1] = e end
    add(setvText(parent, row.label, -730, y + 4, 310, 42, 25, locked and C_HINT or C_DIM, LUI.Alignment.Left))
    local note = row.lock or row.note
    if note then add(setvText(parent, note, -730, y + (noteY or 47), 330, 32, noteSize or 18, C_HINT, LUI.Alignment.Left)) end
    local n, gap, x0, total = #row.opts, 8, -390, 1340
    local w = math.floor((total - gap * (n - 1)) / n)
    local fs = (n > 6) and 20 or 23
    local h = bh or 92
    local ids = {}
    for i = 1, n do
      local opt, key = row.opts[i], 'setv_' .. row.key .. '_' .. i
      ids[i] = key
      local x = x0 + (i - 1) * (w + gap)
      if locked then
        add(setvBtn(parent, key, opt[2], x, y, w, h, nil, fs, true))
      else
        add(setvBtn(parent, key, opt[2], x, y, w, h, function() setvApply(row, opt[1]) end, fs))
      end
    end
    rowOptIds[row] = ids
    return made
  end
  -- 自定义界面缩放行：左侧名称+说明，右侧自绘「－ 数值 ＋」三个按钮。
  -- 不走 opts：值直接写 gfx.uiScale，并清掉过期的 i_uiScale 快捷档序号；
  -- 与六档快捷行共用同一个键，setvPaintKey 负责两行同步高亮/显示。
  local function setvScaleSet(row, pct)
    pct = math.floor((tonumber(pct) or 100) + 0.5)
    if pct < STG_SCALE_MIN then pct = STG_SCALE_MIN elseif pct > STG_SCALE_MAX then pct = STG_SCALE_MAX end
    local v = pct / 100
    gfx[row.key] = v
    gfx.ui_scale_pct = pct
    local ik = rowIKey[row]
    gfx[ik] = nil
    local rs = rowsByKey[row.key]
    if rs then
      for i = 1, #rs do
        local r = rs[i]
        if r.opts then
          for j = 1, #r.opts do
            if setvSame(r.opts[j][1], v) then gfx[ik] = j break end
          end
        end
      end
    end
    lab.pendingSettings = true
    setvPaintKey(row.key)
  end
  local function setvScaleRow(parent, row, y, bh, noteY, noteSize)
    local made = {}
    local function add(e) made[#made + 1] = e end
    add(setvText(parent, row.label, -730, y + 4, 310, 42, 25, C_DIM, LUI.Alignment.Left))
    if row.note then add(setvText(parent, row.note, -730, y + (noteY or 47), 330, 36, noteSize or 18, C_HINT, LUI.Alignment.Left)) end
    local h = bh or 92
    local bw, vw, gap = 170, 280, 10
    local x0 = 966 - (bw * 2 + vw + gap * 2)
    add(setvBtn(parent, 'setv_' .. row.key .. '_dec', '－', x0, y, bw, h, function()
      setvScaleSet(row, setvPct(gfx[row.key]) - STG_SCALE_STEP)
    end, 28))
    add(setvBtn(parent, 'setv_' .. row.key .. '_val', tostring(setvPct(gfx[row.key])) .. '%', x0 + bw + gap, y, vw, h, function()
      setvScaleSet(row, 100)
    end, 26))
    setvScaleTexts[row] = setvPaint['setv_' .. row.key .. '_val'].txt
    add(setvBtn(parent, 'setv_' .. row.key .. '_inc', '＋', x0 + bw + vw + gap * 2, y, bw, h, function()
      setvScaleSet(row, setvPct(gfx[row.key]) + STG_SCALE_STEP)
    end, 28))
    return made
  end
  -- 数值行：左侧名称+说明，右侧「－ 数值 ＋」，和自定义界面缩放同一套几何。
  -- 值直接写 gfx[row.key]（走 setvApply），点中间数字恢复 row.def。
  local function setvStepRow(parent, row, y, bh, noteY, noteSize)
    local made = {}
    local function add(e) made[#made + 1] = e end
    add(setvText(parent, row.label, -730, y + 4, 310, 42, 25, C_DIM, LUI.Alignment.Left))
    if row.note then add(setvText(parent, row.note, -730, y + (noteY or 47), 330, 36, noteSize or 18, C_HINT, LUI.Alignment.Left)) end
    local h = bh or 92
    local bw, vw, gap = 170, 280, 10
    local x0 = 966 - (bw * 2 + vw + gap * 2)
    local id = 'setv_' .. row.key
    add(setvBtn(parent, id .. '_dec', '－', x0, y, bw, h, function()
      setvApply(row, setvStepVal(row, gfx[row.key]) - row.num.step)
    end, 28))
    add(setvBtn(parent, id .. '_val', setvStepText(row, gfx[row.key]), x0 + bw + gap, y, vw, h, function()
      setvApply(row, row.def)
    end, 26))
    setvStepTexts[row] = setvPaint[id .. '_val'].txt
    add(setvBtn(parent, id .. '_inc', '＋', x0 + bw + vw + gap * 2, y, bw, h, function()
      setvApply(row, setvStepVal(row, gfx[row.key]) + row.num.step)
    end, 28))
    return made
  end
  local setvShow   -- 行建好之后才有值；页签回调只在点击时用它
  -- 左栏与主卡同高（875）：8 个 88px 页签从 -431 起，步进 95（约 7px 空隙）；完成 88px 贴底。
  for i = 1, #STG_TABS do
    local t = STG_TABS[i]
    setvBtn(ov, 'setv_tab_' .. t[1], t[2], -1068, -431 + (i - 1) * 95, 228, 88,
      function() setvShow(t[1]) end, 26)
  end
  setvBtn(ov, 'setv_done', '完成', -1068, 332, 228, 88, setvClose, 26)
  for _, tab in ipairs({ 'display', 'image', 'detail', 'adv', 'kbm' }) do
    local rows = STG_ROWS[tab]
    tabRows[tab] = {}
    rowMade[tab] = {}
    scrollTop[tab] = 0
    local step, bh, noteY, noteSize = setvMetrics(#rows)
    for i = 1, #rows do
      local row = rows[i]
      local y = -392 + (i - 1) * step
      if row.scale then
        rowMade[tab][i] = setvScaleRow(containers[tab], row, y, bh, noteY, noteSize)
      elseif row.num then
        rowMade[tab][i] = setvStepRow(containers[tab], row, y, bh, noteY, noteSize)
      else
        rowMade[tab][i] = setvRow(containers[tab], row, y, bh, noteY, noteSize)
      end
      local same = rowsByKey[row.key]
      if same then same[#same + 1] = row else rowsByKey[row.key] = { row } end
      local bucket = tabRows[tab]
      bucket[#bucket + 1] = row
      rowIKey[row] = 'i_' .. row.key
    end
  end

  -- Viewport: only complete rows inside [-392, 376] are visible; the rest are moved off-screen.
  local function setvRenderScroll(tab)
    local rows = rowMade[tab]
    if not rows then return end
    local n, top = #rows, scrollTop[tab] or 0
    if n <= SCROLL_VIS then return end
    if top > n - SCROLL_VIS then top = n - SCROLL_VIS elseif top < 0 then top = 0 end
    scrollTop[tab] = top
    for i = 1, n do
      local vis = i > top and i <= top + SCROLL_VIS
      local dy = vis and (-top * SCROLL_STEP) or 2200
      local els = rows[i]
      for j = 1, #els do
        if type(M.setScrollShift) == 'function' then M.setScrollShift(els[j], dy, vis) end
      end
    end
    local sb = scrollBars[tab]
    if sb then
      local maxTop = math.max(1, n - SCROLL_VIS)
      pcall(lpSetFillRGB, sb.up.fill, top > 0 and C_ON or C_OFF)
      pcall(lpSetFillRGB, sb.down.fill, top < maxTop and C_ON or C_OFF)
      local th = math.max(72, math.floor(460 * SCROLL_VIS / n))
      local ty = -238 + math.floor((460 - th) * top / maxTop)
      pcall(sb.thumb.SetAnchorsAndPosition, sb.thumb, 0.5, 0.5, 0.5, 0.5, px(1021), px(1039), px(ty + YOFF), px(ty + th + YOFF))
    end
  end
  local function setvScrollBy(tab, delta)
    local rows = rowMade[tab]
    if not rows or #rows <= SCROLL_VIS then return false end
    local old = scrollTop[tab] or 0
    local nt = math.max(0, math.min(#rows - SCROLL_VIS, old + delta))
    if nt == old then return false end
    scrollTop[tab] = nt
    setvRenderScroll(tab)
    return true
  end
  for _, tab in ipairs({ 'display', 'image', 'detail', 'adv', 'kbm' }) do
    if #rowMade[tab] > SCROLL_VIS then
      local box = containers[tab]
      local up = setvBtn(box, 'setv_scroll_up_' .. tab, '▲', 984, -388, 70, 126, function() setvScrollBy(tab, -1) end, 27)
      local down = setvBtn(box, 'setv_scroll_down_' .. tab, '▼', 984, 250, 70, 126, function() setvScrollBy(tab, 1) end, 27)
      local track = setvRect(box, 1021, -238, 18, 460, C_OFF, 0.85)
      local thumb = setvRect(box, 1023, -238, 14, 180, C_ON, 1)
      scrollBars[tab] = { up = setvPaint['setv_scroll_up_' .. tab], down = setvPaint['setv_scroll_down_' .. tab], track = track, thumb = thumb }
    end
  end

  -- 键鼠页脚注：两句必须在页面上说清（改完回大厅再进对局；默认关是为了稳定性）。
  do
    local box = containers.kbm
    setvText(box, '改完回大厅再进对局：设置提交后才会把键位/灵敏度交给键鼠模块。', -730, 40, 1680, 34, 21, C_HINT, LUI.Alignment.Left)
    setvText(box, '键鼠默认关闭，避免影响稳定性；异常时把「启用键鼠」关掉、重进大厅即可。', -730, 86, 1680, 34, 21, C_HINT, LUI.Alignment.Left)
    setvText(box, '本页只写设置文件里的 gfx 数值，不在设置页里注入任何原生 hook。', -730, 132, 1680, 34, 21, C_HINT, LUI.Alignment.Left)
  end

  -- 键位页：21 个动作；两列 × 每列 11 行，行高 56px（>=44px 稳定可点）、行距 68。
  -- 点一行在候选键之间循环（Mouse1/Mouse2/W/A/S/D/Space/Ctrl/Shift/F/G/V/Tab/None），
  -- 只改当前动作：gfx['kbm_'..action] = 数值键码（None = -1），立即刷新本行文字。
  do
    local box = containers.keys
    local PER, colw, gapx, y0, step, bh = 11, 850, 20, -392, 68, 56
    local keyName, keyIndex, nameIndex, kbmRows = {}, {}, {}, {}
    for i = 1, #STG_KBM_KEYS do
      local k = STG_KBM_KEYS[i]
      keyName[k[1]] = k[2]
      keyIndex[k[1]] = i
      nameIndex[k[2]] = i
    end
    local function kbmShow(act, def)
      local code = tonumber(gfx['kbm_' .. act])
      if code ~= nil then return keyName[code] or 'None' end
      -- 没改过：显示 kbm.js 的多键默认文本（与 ACT 逐项一致，测试会对账）。
      return def .. '（默认）'
    end
    local function kbmNext(act, def)
      local code = tonumber(gfx['kbm_' .. act])
      local idx
      if code ~= nil then
        idx = keyIndex[code]
      else
        -- 没改过：从默认绑定的第一个键开始；它的键名不在候选里就从第一个候选开始。
        local first = tostring(def):match('^[^,]+') or ''
        idx = nameIndex[first]
      end
      local n = #STG_KBM_KEYS
      local pick = idx and (idx % n) + 1 or 1
      -- 沿用 setvApply：只写 gfx 数值 + pendingSettings（不碰任何原生接口）。
      local r = kbmRows[act]
      if r then setvApply(r, STG_KBM_KEYS[pick][1])
      else kbmRows[act] = setvApply({ key = 'kbm_' .. act }, STG_KBM_KEYS[pick][1]) end   -- None = -1
    end
    for i = 1, #STG_KBM_ACTIONS do
      local a = STG_KBM_ACTIONS[i]
      local col, r = math.floor((i - 1) / PER), (i - 1) % PER
      local x = -730 + col * (colw + gapx)
      local y = y0 + r * step
      local id = 'setv_key_' .. a[1]
      setvBtn(box, id, a[2] .. '  ' .. kbmShow(a[1], a[3]), x, y, colw, bh, function()
        kbmNext(a[1], a[3])
        local p = setvPaint[id]
        if p then pcall(p.txt.setText, p.txt, a[2] .. '  ' .. kbmShow(a[1], a[3])) end
      end, 20)
    end
    setvText(box, '点按一行循环候选键：Mouse1 → Mouse2 → W → A → S → D → Space → Ctrl → Shift → F → G → V → Tab → None（不绑定）',
      -730, y0 + PER * step, 1760, 28, 18, C_HINT, LUI.Alignment.Left)
  end

  -- 高级页最后一行是动作（不是取值）：导出日志。和 beta8 一样只置一个标记，
  -- 泵把它发成 'export-logs:'，harness 的 labExportLogs() 负责落盘。
  do
    local box = containers.adv
    local y = -392 + #STG_ROWS.adv * SCROLL_STEP
    setvText(box, '导出日志', -730, y + 4, 300, 36, 22, C_DIM, LUI.Alignment.Left)
    -- 文件位置写死在界面上：崩溃的是别人时，唯一要跟他要的就是这个文件。
    setvText(box, '写 Download/WZM-logs.txt（没权限就落到媒体目录）', -730, y + 42, 330, 26, 15, C_HINT, LUI.Alignment.Left)
    local expTip = setvText(box, '', 140, y + 24, 700, 34, 18, C_HINT, LUI.Alignment.Left)
    setvBtn(box, 'setv_export_logs', '导出日志', -400, y, 500, 76, function()
      local lb = rawget(_G, 'ProjectWZMLocalCustomization')
      if type(lb) ~= 'table' then return end
      lb.exportLogs = true
      pcall(expTip.setText, expTip, '已排队：1 秒后写到 Download/WZM-logs.txt')
    end, 21)
  end

  local cn, NAME_MAX, CHARS = containers.name, 16, 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-'
  setvText(cn, '玩家名（本地字符键盘；与启动页共用，最多 16 字）', -730, -392, 900, 32, 18, C_HINT, LUI.Alignment.Left)
  local nameVal = setvText(cn, st.name, -730, -352, 900, 60, 30, C_TXT, LUI.Alignment.Left)
  local COLS, CW, CH, STEP = 10, 150, 62, 160
  for i = 1, #CHARS do
    local ch = CHARS:sub(i, i)
    local col, r = (i - 1) % COLS, math.floor((i - 1) / COLS)
    setvBtn(cn, 'setv_chr_' .. i, ch, -730 + col * STEP, -280 + r * 72, CW, CH, function()
      if #st.name < NAME_MAX then st.name = st.name .. ch nameVal:setText(st.name) end
    end, 24)
  end
  local ny = -280 + math.ceil(#CHARS / COLS) * 72
  setvBtn(cn, 'setv_name_del', '退格', -730, ny, 200, 66, function()
    st.name = st.name:sub(1, math.max(0, #st.name - 1)) nameVal:setText(st.name)
  end, 21)
  setvBtn(cn, 'setv_name_clr', '清空', -510, ny, 200, 66, function()
    st.name = '' nameVal:setText('(空)')
  end, 21)
  setvBtn(cn, 'setv_name_ok', '保存名字', -290, ny, 280, 66, function()
    if st.name == '' then st.name = 'NextUser' end
    lab.pendingName = st.name
    nameVal:setText(st.name)
  end, 21)
  local ca = containers.about
  setvText(ca, 'WZM Next Project', -730, -392, 1400, 64, 40, C_ON, LUI.Alignment.Left)
  setvText(ca, '使命召唤：战区手游 3.10 国内版离线改造', -730, -320, 1500, 40, 24, C_TXT, LUI.Alignment.Left)
  local about = {
    '汉化：界面、菜单、提示全部中文，保留原版手感',
    '更多功能：本地对局、人机、配装、战斗增益、局域网联机',
    '稳定：引导体错误隔离，异常自动记录并可一键导出',
    '性能：画质分级、渲染缩放、可选 CPU 线程优化',
  }
  for i = 1, #about do
    setvText(ca, about[i], -730, -246 + (i - 1) * 44, 1700, 36, 20, C_TXT, LUI.Alignment.Left)
  end
  setvText(ca, '开发者：BroNekoX', -730, 24, 900, 34, 20, C_DIM, LUI.Alignment.Left)
  setvText(ca, '致谢项目', -730, 66, 900, 34, 20, C_ON, LUI.Alignment.Left)
  setvText(ca, 'WZM Recomp：基于该版本深度优化打造。开发者：Takure', -730, 108, 1700, 36, 20, C_TXT, LUI.Alignment.Left)
  setvText(ca, 'WZM-yueye(pro): 参考一些功能。开发者：月野枫溪', -730, 150, 1700, 36, 20, C_TXT, LUI.Alignment.Left)
  setvText(ca, 'WZM工具箱：参考一些功能。开发者：Iris', -730, 192, 1700, 36, 20, C_TXT, LUI.Alignment.Left)
  setvText(ca, 'WZM3.10-KSR（iOS）：参考 iOS 版实现。作者：KingSoftRain', -730, 234, 1700, 36, 20, C_TXT, LUI.Alignment.Left)
  local function setvVisible(c, on)
    if c then pcall(c.SetVisible, c, on and true or false) end
  end
  local shownTab
  setvShow = function(name)
    if shownTab == name then return end
    local prev = shownTab
    if prev then
      setvVisible(containers[prev], false)
    else
      for i = 1, #STG_TABS do
        local k = STG_TABS[i][1]
        if k ~= name then setvVisible(containers[k], false) end
      end
    end
    setvVisible(containers[name], true)
    setvPaintBtn('setv_tab_' .. name, true)
    if prev then setvPaintBtn('setv_tab_' .. prev, false) end
    local rr = tabRows[name]
    if rr then for i = 1, #rr do setvPaintRow(rr[i]) end end
    if type(M.registerScroll) == 'function' then
      if rowMade[name] and #rowMade[name] > SCROLL_VIS then
        M.registerScroll('labsettings', -790, -392, 1850, 768, SCROLL_STEP, function(dd) setvScrollBy(name, dd) end)
        setvRenderScroll(name)
      else
        M.unregisterScroll('labsettings')
      end
    end
    shownTab = name
  end
  setvShow('display')

  -- 返回键：引擎把 B/back 发给最上层可聚焦元素的链，点过我们的按钮后就会冒到 overlay。
  ov:registerEventHandler('button_secondary', function() setvClose() return true end)
  for _, ev in ipairs({ 'back', 'menu_back', 'ui_back', 'menu_backbutton', 'on_back' }) do
    pcall(function() ov:registerEventHandler(ev, function() setvClose() return true end) end)
  end
  -- nativeBase 的 MobileBackButton 和本地对局页同一个按钮：绑成同一个 setvClose，
  -- 否则它的默认行为只把菜单出栈，会先出现空大厅再等引擎自己重建。
  local nb = findById(ov, 'MobileBackButton')
  if nb then pcall(function() nb:registerEventHandler('button_action', function() setvClose() return true end) end) end
  setvOv, setvAttached = ov, true
  return ov
end

-- 菜单页入口：Beta8 里 CP（商店）按钮打开的就是这条路 ——
-- MenuBuilder.registerType('labcfgmenu', M.buildCfg) + RequestAddMenu。
-- 「把一层 UIElement 塞进大厅菜单」的 overlay 在这个版本的大厅上挂不住（点了没反应），
-- 所以入口回到菜单页，内容换成这里的新版选项。
function M.buildCfg(controller)
  -- 骨架用 lab_page 的原生页（mobilegmsmenu）：它已经清掉原生卡片/确认键，
  -- 是本地对局页那条验证过的路径，别在这里再拼一份。
  local menu
  if type(M.nativeBase) == 'function' then
    local ok, m = pcall(M.nativeBase, controller, '高级选项')
    if ok and m then menu = m end
  end
  if not menu then
    local ok, m = pcall(MenuBuilder.BuildRegisteredType, 'uielement', controller or 0)
    if ok and m then menu = m end
  end
  if not menu then return nil end
  menu.id = 'labcfgpage'
  return M.buildSettingsInto(menu)
end

-- ==================== part_pchub.lua ====================
-- ============================================================================
-- PC 版大厅（WZMPcHub）—— 完整移植 wzmGraphics.lua 的 G.pcHub 一套
-- ----------------------------------------------------------------------------
-- 来源：work/tmp/foreign_new/gfx.txt（最新参考包）
--   G.pcHub          2506-2653   顶栏 / 左列 6 卡 / START MATCH / 阵营卡 / LOBBY / 背景+半身像
--   G.pcHubHide      2266-2271   原生 hub 逐项隐藏（老外列表原样 11 项）
--   G.pcUnhub        2244-2264   拆掉我们的树，把原控件的 alpha / 输入还回去
--   G.pcTorsoName    2228-2241   当前干员皮肤的半身像材质（_portrait -> _torso）
--   G.pcSideUpdate   1833-1849   阵营卡：选中黄底、WARZONE 侧隐藏、提示随平台变
--   G.pcLobbyUpdate  1810-1831   LOBBY 列表：人数、房主条 / 房主 / 你 / 阵营标记
--   G.side/sideSet   1680-1714   阵营读写；SIDES/SIDECOL 常量
--   START MATCH 状态机 sc*         2272-2505
--   helpers         1252-1404   nfPin / nfHide / hideKeep / press / rect / text / hit / mapImage
--
-- 只做汉化：坐标、尺寸、层级、点击区、按钮去向全部照原文（文案在下方逐条中文）。
-- 本文件由 tools/clean_base.py 的 PAGE_PARTS 拼进 lab_page.lua 同一个 chunk，
-- 所以直接用那边的本地符号：px / fullscreen / findById / pressWidget / BOT_NAMES /
-- BR_MAPS / C_PANEL C_ON C_TXT C_TXT_ON C_DIM C_HINT / TS / YOFF / UIK / M。
-- 自己的东西全部挂在 local PH 上，不新增 chunk 级 local —— 整个页面是同一个 chunk，
-- 每多一个 chunk 级 local 都在逼近 Lua 5.1 的 200 上限（8 段拼完已经很满）。
--
-- deps 契约见 reverse/findings/PC-HUB-CONTRACT.md。deps 缺动作时按钮**不做静默 no-op**：
-- 底部提示行显示「未接线: <动作>」，同时写 ProjectWZMPageError 供日志抓。
-- ============================================================================

local PH = { cur = nil, ticks = 0, opData = {},
             navItems = setmetatable({}, { __mode = 'k' }), navFocus = {} }

-- 老外 ACCENT/DARK/PANEL/GREY（15000660/723466/1579290/10066329）→ 本包配色常量
PH.ACCENT  = C_ON
PH.DARK    = C_TXT_ON
PH.PANEL   = C_PANEL
PH.GREY    = C_DIM
PH.HILITE  = 0xDDDDDD
PH.SUB     = 0x404040      -- START MATCH 副行 / 老外 4210752
PH.SC_GREY = 0x6C6C6C      -- 开局进行中（老外 G.SC_GREY 7105644）
PH.SC_WAIT = 0x484848      -- 等房主（老外 G.SC_WAIT 4737096）
PH.HINTCOL = 0xE4534E      -- 未接线 / 出错提示（只在我们自己的提示行出现）
-- 老外 SIDES = {[0]='SPECGRU',[1]='KORTAC'}；SIDECOL 7123199/16747076
PH.SIDES   = { [0] = '特别小组', [1] = '战术核心' }
PH.SIDECOL = { [0] = 0x6CB0FF, [1] = 0xFF8A44 }
PH.SQUADNAME = { [1] = '大逃杀 · 单人', [2] = '大逃杀 · 双人', [3] = '大逃杀 · 三人', [4] = '大逃杀 · 四人' }
-- 老外 tab 宽度 = 34 + 16 × 英文标签长度：PLAY 4 / WEAPONS 7 / OPERATORS 9 / BARRACKS 8。
-- 汉化后保持原文宽度（只换字，不动位置）。
PH.TABW    = { 98, 146, 178, 162 }
PH.NAVDIR  = { U = { 0, -1 }, D = { 0, 1 }, ['<'] = { -1, 0 }, ['>'] = { 1, 0 } }

-- 手柄导航接线点（老外 G.navAdd）：PH.hit 给每个点击区建好后就调它。这里用转发函数，
-- 因为 navAdd 在下面才定义（调用时才解析）。不接也能用触摸 / 鼠标。
-- 名字不带 __lab / ProjectWZM 前缀，契约测试的「先写后读」不适用；但为了顺序清楚，
-- 写在这里（PH.hit 的 rawget 之前）。
rawset(_G, 'WZMPcHubNav', function(root, id, x, y, w, h, action)
  PH.navAdd(root, id, x, y, w, h, action)
end)
-- JS 侧（src/js/pad_nav.js）只在它为 1 时采集/推送手柄字母；navTick/navForget 负责置位。
rawset(_G, '__labPadWant', 0)

-- ---------------------------------------------------------------- 基础绘制
-- 老外 rect()：整屏 0.5 锚点 + 绝对 1080p 坐标；px() 带 UIK（[ui] uiScale）缩放
function PH.rect(p, x, y, w, h, c, a)
  local e = LUI.UIImage.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  e:SetRGBFromInt(c)
  e:SetAlpha(a or 1)
  p:addElement(e)
  return e
end

-- 老外 text()：默认左对齐（第 8 参 left=true 在原文里就是左对齐）
function PH.text(p, v, x, y, w, h, size, color, align)
  local e = LUI.UIText.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  e:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
  e:SetFontSize(px(size))
  e:SetAlignment(align or LUI.Alignment.Left)
  e:SetRGBFromInt(color or C_TXT)
  e:setText(v)
  p:addElement(e)
  return e
end

function PH.colored(e, c)
  if e and e.SetRGBFromInt then pcall(e.SetRGBFromInt, e, c) end
  return e
end

-- 老外 hit()：一块没有填充的点击区。回调在引擎事件里跑，抛错会打断输入泵，
-- 所以这里只记录到 ProjectWZMPageError（lab_page 自己的 button/hubHit 也是这个做法），
-- 失败不会被吞掉：日志和底部提示行都能看到。
function PH.hit(p, id, x, y, w, h, fn)
  local e = LUI.UIButton.new()
  e.id = id
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  local function run()
    local ok, err = pcall(fn)
    if not ok then rawset(_G, 'ProjectWZMPageError', 'pchub:' .. tostring(err)) end
    return true
  end
  e:registerEventHandler('button_action', run)
  e:registerEventHandler('button_action_disable', run)
  p:addElement(e)
  -- 手柄导航接线点（老外 G.navAdd）：文件开头已经 rawset 好（PH.navAdd 的转发）。
  -- 它只登记矩形和动作，不碰事件；触摸 / 鼠标路径完全不变。
  local nav = rawget(_G, 'WZMPcHubNav')
  if type(nav) == 'function' then pcall(nav, p, id, x, y, w, h, fn) end
  return e
end

-- 老外 mapImage()：引擎自己的地图加载图。MP.GetLobbyMapImage 在离线档案里可能给 nil、
-- RegisterMaterial 会对 nil 炸 —— 这是引擎 API 可能不存在的地方，原文也是 pcall。
function PH.mapImage(p, ref, x, y, w, h)
  local e = LUI.UIImage.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  local ok = pcall(function() e:setImage(RegisterMaterial(MP.GetLobbyMapImage(ref))) end)
  if not ok then e:SetRGBFromInt(0x282828) end
  p:addElement(e)
  return e
end

-- ---------------------------------------------------------------- 藏原生 hub
-- 老外 G.nfPin（1252-1287）：给控件包一层 SetAlpha，pin 住之后引擎每一次 SetAlpha 都被
-- 改成 0，原值记在 _pchubA0（还原用）。只 SetVisible(false) 不行 —— 引擎会自己把 hub
-- 重新显示出来，所以必须把 alpha 钉死。
function PH.pin(w, tag)
  if not w then return false end
  if w._pchubPin then return true end
  local base = w.SetAlpha
  if type(base) ~= 'function' then return false end   -- 没有 SetAlpha 的容器：调用方直接置 0
  w.SetAlpha = function(self, a, ...)
    if self._pchubPin then
      self._pchubPinA = a
      return base(self, 0, ...)
    end
    return base(self, a, ...)
  end
  local low = w.setAlpha
  if type(low) == 'function' and low ~= base then
    w.setAlpha = function(self, a, ...)
      if self._pchubPin then
        self._pchubPinA = a
        return low(self, 0, ...)
      end
      return low(self, a, ...)
    end
  end
  if w._pchubA0 == nil then
    local ok, a = pcall(function() return w:GetAlpha() end)
    if ok then w._pchubA0 = a end
  end
  w:SetAlpha(0)          -- 还没打标记：这次走原函数，真的置 0
  w._pchubPin = tag or 'pchub'
  return true
end

-- def：调用方给的默认 alpha。记录值是 0 有两种来源 —— 控件本来就被引擎藏着，或者我们在它
-- 淡入完成前就 pin 了。后者还原成 0 会让手机版大厅少一块（上游 G.pcUnhubFix，gfx:6054-6066，
-- 就是治这个），所以 0 按 def 兜底；仍没有 def 才回 1。
function PH.unpin(w, def)
  if not w or not w._pchubPin then return end
  local a = w._pchubA0
  if a == nil or a == 0 then a = def or 1 end
  w._pchubPin = nil
  w._pchubA0 = nil
  -- 还原顺序：先让 SetAlpha 回到原函数（_pchubPin 已清），再给回 alpha
  pcall(w.SetAlpha, w, a)
  if w._pchubNoIn then
    w._pchubNoIn = nil
    for _, f in ipairs({ 'SetHandleMouseTree', 'SetHandleTouchTree', 'SetHandleMouse' }) do
      if w[f] then pcall(w[f], w, true) end
    end
    if w.SetFocusable then pcall(w.SetFocusable, w, true) end
  end
end

-- 老外 hideKeep（1348-1356）：pin + 一次性关掉鼠标 / 触摸 / 焦点
function PH.hideKeep(w, tag)
  if not w then return end
  if w._pchubPin and w._pchubNoIn then return end   -- 稳态：已经钉死并关输入，直接返回
  if w._pchubA0 == nil and not w._pchubPin then
    local ok, a = pcall(function() return w:GetAlpha() end)
    if ok and a and a ~= 0 then w._pchubA0 = a end
  end
  local pinned = PH.pin(w, tag)
  if not pinned then
    local ok, a = pcall(function() return w:GetAlpha() end)
    if ok and a and a ~= 0 then pcall(w.SetAlpha, w, 0) end
  end
  if not w._pchubNoIn then
    w._pchubNoIn = true
    for _, f in ipairs({ 'SetHandleMouseTree', 'SetHandleTouchTree', 'SetHandleMouse' }) do
      if w[f] then pcall(w[f], w, false) end
    end
    if w.SetFocusable then pcall(w.SetFocusable, w, false) end
  end
end

-- 老外 G.pcHubHide（2266-2271）：原生 hub 的 11 项，缺一项不影响后面的。
-- 展开写（不建 ws 表/闭包）：每 5 拍调用，稳态下各 hideKeep 已早退。
function PH.hubHide(menu, deps)
  if not menu then return 0 end
  local L = menu.MobileMainHubLayout
  local n = 0
  local w = L and L.MobilePlayPanel
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = L and L.MobileMainHubBottomLeftMenuStack
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = L and L.HeaderRight
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = L and L.HeaderLeft
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = L and L.TopoSeasonHeader
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = L and L.MatchSummaryBtn
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = L and L.SeasonGlow
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = L and L.Glow
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = L and L.MatchmakingBanner
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = menu.MobileEventCountdownPanel
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  w = menu.PleaseWait
  if w then PH.hideKeep(w, 'pchub') n = n + 1 end
  return n
end

-- ---------------------------------------------------------------- deps 转发
-- 一个动作优先走 deps 的「函数」形态，其次走「原生控件」形态（deps.press），
-- 两个都没有就明确报「未接线」——不静默 no-op。
function PH.press(st, w)
  if not w then return false end
  local d = st.deps
  if type(d.press) == 'function' then d.press(w) else pressWidget(w) end
  return true
end

function PH.act(st, fname, wname, a1, a2)
  local d = st.deps
  if type(d[fname]) == 'function' then
    d[fname](a1, a2)
    return true
  end
  if wname then
    local w = d[wname]
    if w then return PH.press(st, w) end
  end
  PH.unwired(st, fname)
  return false
end

function PH.unwired(st, what)
  rawset(_G, 'ProjectWZMPageError', 'pchub:unwired:' .. tostring(what))
  PH.hint(st, '未接线: ' .. tostring(what) .. '（见 reverse/findings/PC-HUB-CONTRACT.md）')
end

function PH.hint(st, msg)
  st.hint = msg
  if st.hintEl then pcall(st.hintEl.setText, st.hintEl, msg) end
end

-- ---------------------------------------------------------------- 数据（真实来源）
-- 老外 playSummary（1488-1510）的移植：数据全来自 deps.lab 和引擎自己的地图/模式表，
-- 不编造、不镜像写回。
function PH.isMPMap(ref)
  for _, m in ipairs(rawget(_G, 'ProjectWZMMPMaps') or {}) do
    if m.ref == ref then return true end
  end
  return false
end

function PH.diff(v)
  v = tonumber(v) or 0
  if v < 0 then v = 0 end
  v = math.floor(v)
  return BOT_NAMES[v + 1] or ('等级 ' .. tostring(v + 1))
end

function PH.summary(st, sd)
  local lab = st.deps.lab
  if type(lab) ~= 'table' then return '', '', '' end
  local ref = lab.selectedMap or ''
  local maps = rawget(_G, 'ProjectWZMMPMaps')
  local modes = rawget(_G, 'ProjectWZMMPModes')
  local res = rawget(_G, 'ProjectWZMBRResurgence')
  local fb = rawget(_G, 'ProjectWZMFriendlyBots')
  local eb = rawget(_G, 'ProjectWZMEnemyBots')
  if sd == nil then sd = PH.side(st) end
  -- 稳态只按输入比对命中缓存：表是启动期挂的，长度覆盖经典图合并；换 lab/deps 时
  -- lab 或函数结果不等也会失效（PH.build 换 st 后缓存随旧 st 一起丢）。
  local c = st.sumC
  if c and c.ok and c.lab == lab and c.ref == ref and c.maps == maps and c.modes == modes
     and c.res == res and c.resV == (res and res[ref])
     and c.mapsN == (maps and #maps) and c.modesN == (modes and #modes)
     and c.fb == fb and c.eb == eb and c.sd == sd
     and c.mpMode == lab.mpMode and c.allies == lab.botsAllies and c.opp == lab.botsOpponents
     and c.botsMP == lab.botsMP and c.diffOpp == lab.botDifficultyOpponents and c.diff == lab.botDifficulty
     and c.squad == lab.squadSize and c.bv == lab.botsVerdansk and c.brb == lab.botsRebirth
     and c.brDiff == lab.brDifficulty and c.brRes == lab.brResurgence then
    return c.m1, c.m2, c.m3
  end
  local mapName = ref ~= '' and ref or '未 选 地 图'
  if maps then
    for i = 1, #maps do
      local m = maps[i]
      if m.ref == ref then mapName = m.name end
    end
  end
  if BR_MAPS then
    for i = 1, #BR_MAPS do
      local m = BR_MAPS[i]
      if m.ref == ref then mapName = m.name end
    end
  end
  local isMP = false
  if maps then
    for i = 1, #maps do
      if maps[i].ref == ref then isMP = true break end
    end
  end
  local mode, bots
  if isMP then
    mode = '团队死斗'
    local ffa = false
    if modes then
      for i = 1, #modes do
        local m = modes[i]
        if m.ref == lab.mpMode then
          mode = m.name
          ffa = m.ffa and true or false
        end
      end
    end
    local a = tonumber(lab.botsAllies) or tonumber(fb)
    local o = tonumber(lab.botsOpponents) or tonumber(eb)
    if not a or not o then
      local b = type(lab.botsMP) == 'number' and lab.botsMP or 11
      a = math.floor(b / 2)
      o = b - a
    end
    local d = PH.diff(lab.botDifficultyOpponents or lab.botDifficulty)
    if ffa then
      bots = (a + o) .. ' 人机  |  ' .. d
    else
      bots = PH.sidename(sd) .. ' ' .. a .. '  vs  ' .. PH.sidename(1 - sd) .. ' ' .. o .. '  |  ' .. d
    end
  else
    local sq = tonumber(lab.squadSize) or 2
    mode = PH.SQUADNAME[sq] or '大逃杀'
    local b = ref == 'mp_mgl_verdansk' and lab.botsVerdansk or lab.botsRebirth
    if type(b) ~= 'number' then b = 31 end
    bots = b .. ' 人机  |  ' .. PH.diff(lab.brDifficulty)
    if (tonumber(lab.brResurgence) or 1) ~= 0 and res and res[ref] then
      mode = mode:gsub('大逃杀', '大逃杀 · 复苏')
    end
  end
  mapName = tostring(mapName or '')
  mode = tostring(mode or '')
  bots = tostring(bots or '')
  if not c then c = {} st.sumC = c end
  c.ok = true
  c.lab, c.ref, c.maps, c.modes, c.res, c.resV = lab, ref, maps, modes, res, res and res[ref]
  c.mapsN, c.modesN = maps and #maps, modes and #modes
  c.fb, c.eb, c.sd = fb, eb, sd
  c.mpMode, c.allies, c.opp = lab.mpMode, lab.botsAllies, lab.botsOpponents
  c.botsMP, c.diffOpp, c.diff = lab.botsMP, lab.botDifficultyOpponents, lab.botDifficulty
  c.squad, c.bv, c.brb = lab.squadSize, lab.botsVerdansk, lab.botsRebirth
  c.brDiff, c.brRes = lab.brDifficulty, lab.brResurgence
  c.m1, c.m2, c.m3 = mapName, mode, bots
  return mapName, mode, bots
end

-- 老外 rulesSummary（1475-1482）：本包的规则在 lab.matchRules（lab_page 的摘要同源）
function PH.rules(st)
  local lab = st.deps.lab
  local r = type(lab) == 'table' and lab.matchRules or nil
  if type(r) ~= 'table' then return '默 认 规 则' end
  local m = tonumber(r.minutes)
  local s = tonumber(r.score)
  local sp = tonumber(r.spawn)
  local c = st.ruleC
  if c and c.m == m and c.s == s and c.sp == sp then return c.t end
  local t
  if m and m > 0 then t = '时长 ' .. m .. ' 分' end
  if s and s > 0 then
    if t then t = t .. '，分数 ' .. s else t = '分数 ' .. s end
  end
  if sp then
    if t then t = t .. '，重生 ' .. sp .. ' 秒' else t = '重生 ' .. sp .. ' 秒' end
  end
  if not t then t = '默 认 规 则' end
  if #t > 60 then
    local i = 59
    while i > 1 do
      local b = t:byte(i)
      if b and b >= 0x80 and b < 0xC0 then i = i - 1 else break end
    end
    t = t:sub(1, i - 1) .. '…'
  end
  if c then c.m, c.s, c.sp, c.t = m, s, sp, t
  else st.ruleC = { m = m, s = s, sp = sp, t = t } end
  return t
end

function PH.lobbyGamertag()
  local g = tostring(Lobby.GetLobbyHostGamertag(0) or '')
  if not g:find('xhash', 1, true) and g:sub(1, 1) ~= '@' then
    return (g:gsub('%(.*$', ''))
  end
  return nil
end

function PH.name(st)
  local d = st.deps
  -- 名字原文（ProjectWZMLabPlayerName）是全局唯一源：原文和 deps.name 函数都没变就
  -- 不重跑 cleanName（它逐字节建表/切片，每拍调用只产生垃圾）。改名后原文变 → 立刻重算。
  local raw = rawget(_G, 'ProjectWZMLabPlayerName')
  local c = st.nameCache
  if raw ~= nil and c and c.fn == d.name and c.raw == raw then return c.v end
  local nm
  if type(d.name) == 'function' then
    local ok, v = pcall(d.name)
    if ok and type(v) == 'string' then nm = v end
  end
  if nm == nil or nm == '' then
    -- 引擎 API：离线档案里可能没有，原文也是 pcall（gfx:2568）
    local ok, v = pcall(PH.lobbyGamertag)
    if ok and type(v) == 'string' then nm = v end
  end
  if nm == nil or nm == '' then nm = '玩家' end
  local out = tostring(nm)
  if raw ~= nil and type(d.name) == 'function' then
    if c then c.fn, c.raw, c.v = d.name, raw, out
    else st.nameCache = { fn = d.name, raw = raw, v = out } end
  end
  return out
end

-- 老外 pcTorsoName（2228-2241）：当前干员皮肤的半身像（_portrait -> _torso）。
-- OPERATOR 这一套在离线档案里可能不存在，全部 pcall（原文相同）。
function PH.torsoName(lab, side)
  local O = rawget(_G, 'OPERATOR')
  if type(O) ~= 'table' then return nil end
  local ok, ref = pcall(O.GetEquippedOperatorRef, 0, tonumber(side) or 0)
  if not ok or type(ref) ~= 'string' or ref == '' then return nil end
  local op = PH.opData[ref]
  if not op then
    local ok2, all = pcall(O.GetAllOperatorsDataTable, 0)
    for _, o in ipairs((ok2 and all) or {}) do
      if o.ref == ref then op = o end
    end
    PH.opData[ref] = op or false
  end
  if not op then return nil end
  -- 皮肤扫描（最多整张 skins 表）只在 (O, ref, sref) 变了才做；两个源值仍每拍读。
  local ok4, v4 = pcall(O.GetEquippedItemForLootType, 0, ref, 8)
  local sref = ok4 and v4 or nil
  local tc = PH.torsoCache
  if tc and tc.O == O and tc.ref == ref and tc.sref == sref and tc.op == op then return tc.v end
  local ok3, sk = pcall(O.GetSkinsTableForOperator, op)
  local torso
  local srefS = tostring(sref)
  for _, s in ipairs((ok3 and sk) or {}) do
    if (s.ref == sref or tostring(s.lootIndex) == srefS)
       and type(s.lootImage) == 'string' and s.lootImage:find('_portrait$') then
      torso = s.lootImage:gsub('_portrait$', '_torso')
      break
    end
  end
  if torso == nil then torso = op.torsoImage end
  if tc then tc.O, tc.ref, tc.sref, tc.op, tc.v = O, ref, sref, op, torso
  else PH.torsoCache = { O = O, ref = ref, sref = sref, op = op, v = torso } end
  return torso
end

function PH.android(st)
  local d = st and st.deps or nil
  if d and d.android ~= nil then return d.android and true or false end
  local c = rawget(_G, 'WZM_CFG')
  if type(c) == 'table' and c.platform ~= nil then return c.platform == 'android' end
  return true      -- 本包只出 Android：默认按 Android 的文案（GRAPHICS，不带 F10）
end

function PH.menuBg(st)
  local d = st.deps
  if type(d.menuBg) == 'function' then
    local ok, v = pcall(d.menuBg)
    if ok then return v and true or false end
  end
  return false     -- 老外默认：cfg 里没有 menu_bg 时显示 3D 场景，不显示图片
end

-- ---------------------------------------------------------------- 阵营（side）
-- 老外 G.side / G.sideSet（1682-1714）
function PH.side(st)
  local d = st.deps
  if type(d.side) == 'function' then
    local ok, v = pcall(d.side)
    if ok and tonumber(v) ~= nil then return tonumber(v) == 1 and 1 or 0 end
  end
  return tonumber(st.side) == 1 and 1 or 0
end

function PH.sidename(s)
  return PH.SIDES[(tonumber(s) == 1) and 1 or 0] or ''
end

function PH.sideSet(st, s)
  s = (tonumber(s) == 1) and 1 or 0
  st.side = s
  local d = st.deps
  if type(d.sideSet) == 'function' then
    d.sideSet(s)
  else
    PH.unwired(st, 'sideSet')
  end
  PH.drawSide(st)
end

function PH.section(st)
  local d = st.deps
  if type(d.section) == 'function' then
    local ok, v = pcall(d.section)
    if ok then return v end
  end
  return nil
end

function PH.sectionTextFor(s)
  if s == 'wz' then return 'WZM  |  大逃杀  >' end
  if s == 'mp' then return 'WZM  |  多人对战  >' end
  return 'WZM  |  选择模式  >'
end

function PH.sectionText(st)
  return PH.sectionTextFor(PH.section(st))
end

-- 老外 pcSideUpdate（1833-1849）
-- s 可由 tick 预读传入，避免同一拍再问一次 deps.side。颜色/alpha/文案只在值变时才写。
function PH.drawSide(st, s)
  local el = st.sideEl
  if not el then return end
  if s == nil then s = PH.side(st) end
  local sec = PH.section(st)
  local wz = sec == 'wz'      -- [section] 战区侧只有一个干员：阵营卡隐藏
  for k = 0, 1 do
    local e = el[k]
    if e then
      local fc = k == s and PH.ACCENT or PH.PANEL
      if e.fc ~= fc then
        if pcall(e.f.SetRGBFromInt, e.f, fc) then e.fc = fc end
      end
      local tc = k == s and PH.DARK or PH.GREY
      if e.tc ~= tc then
        if pcall(e.t.SetRGBFromInt, e.t, tc) then e.tc = tc end
      end
      local fa = wz and 0 or 0.95
      if e.fa ~= fa then
        if pcall(e.f.SetAlpha, e.f, fa) then e.fa = fa end
      end
      local ta = wz and 0 or 1
      if e.ta ~= ta then
        if pcall(e.t.SetAlpha, e.t, ta) then e.ta = ta end
      end
    end
  end
  local la = wz and 0 or 1
  if st.sideLbl and st.sideLblA ~= la then
    if pcall(st.sideLbl.SetAlpha, st.sideLbl, la) then st.sideLblA = la end
  end
  if st.sideHint then
    local htxt = PH.android(st) and '点按切换' or 'X / T  切换'
    if st.sideHintText ~= htxt then
      if pcall(st.sideHint.setText, st.sideHint, htxt) then st.sideHintText = htxt end
    end
    if st.sideHintA ~= la then
      if pcall(st.sideHint.SetAlpha, st.sideHint, la) then st.sideHintA = la end
    end
  end
  st.sideShown = s
  st.sideSec = sec or ''
end

-- ---------------------------------------------------------------- 大厅列表（LOBBY）
function PH.lobby(st)
  local d = st.deps
  local list
  if type(d.lobby) == 'function' then
    local ok, v = pcall(d.lobby)
    if ok and type(v) == 'table' then list = v end
  end
  if list and #list > 0 then return list end
  -- 无房列表（solo）每拍都回退到「你自己一行」：复用这一行，不每拍新建两张表。
  local f = st.soloLobby
  if not f then
    f = { { name = '', host = false, me = true, side = 0 } }
    st.soloLobby = f
  end
  local m = f[1]
  m.name, m.host, m.me, m.side = PH.name(st), false, true, PH.side(st)
  return f
end

-- deps.lobbyRole 接的是 lanRoomRole（boot_gate.lua），要扫 activeParty 成员。
-- 同一拍只算一次：PH.ticks 在 tick 开头自增，拍内所有调用共用同一个值。
function PH.guest(st)
  if PH.guestTick == PH.ticks and PH.guestCache ~= nil then return PH.guestCache end
  local v = PH.guestCalc(st)
  PH.guestTick, PH.guestCache = PH.ticks, v
  return v
end

function PH.guestCalc(st)
  local d = st.deps
  if type(d.lobbyRole) == 'function' then
    local ok, r = pcall(d.lobbyRole)
    if ok then return r == 'guest' end
  end
  local list = PH.lobby(st)
  local host, me = false, false
  for _, m in ipairs(list) do
    if m.host then host = true end
    if m.me and m.host then me = true end
  end
  return host and not me and #list > 1
end

-- 老外 pcLobbyUpdate（1810-1831）
-- 逐项记账而不是每 5 拍拼一次 sig 串：内容没变直接返回，变了也先重填快照再重建。
function PH.drawLobby(st)
  local h = st.lobbyHolder
  if not h then return end
  local list = PH.lobby(st)
  local n = #list
  local d = st.lobbySnap
  if d and d.n == n then
    local same = true
    for i = 1, n do
      local m = list[i]
      if d.name[i] ~= tostring(m.name) or d.host[i] ~= (m.host and true or false)
         or d.side[i] ~= tostring(m.side) then same = false break end
    end
    if same then return end
  end
  if not d then
    d = { name = {}, host = {}, side = {} }
    st.lobbySnap = d
  end
  d.n = n
  local c = h:getFirstChild()
  while c do
    local nx = c:getNextSibling()
    pcall(c.RemoveFromParent, c)
    c = nx
  end
  local wz = PH.section(st) == 'wz'
  PH.text(h, '大 厅', 480, -297, 300, 30, 24, PH.ACCENT)
  PH.text(h, n .. ' 人', 630, -295, 300, 30, 22, PH.GREY)
  for i = 1, n do
    local m = list[i]
    d.name[i] = tostring(m.name)
    d.host[i] = m.host and true or false
    d.side[i] = tostring(m.side)
    local y = -258 + (i - 1) * 58
    PH.rect(h, 480, y, 450, 52, PH.PANEL, 0.88)
    if m.host and n > 1 then PH.rect(h, 480, y, 6, 52, PH.ACCENT, 1) end
    PH.text(h, string.upper(tostring(m.name or '')), 500, y + 10, 235, 32, 26)
    local sd = (tonumber(m.side) == 1) and 1 or 0
    if m.side ~= nil and not wz then
      PH.colored(PH.text(h, PH.sidename(sd), 740, y + 14, 95, 26, 18), PH.SIDECOL[sd])
    end
    if m.host and n > 1 then
      PH.colored(PH.text(h, '房主', 830, y + 14, 90, 26, 18), PH.ACCENT)
    elseif m.me then
      PH.colored(PH.text(h, '你', 840, y + 14, 80, 26, 18), PH.GREY)
    end
  end
end

-- ---------------------------------------------------------------- START MATCH 状态机
-- 老外 sc*（2272-2505）的移植。数据源换成 deps（startPhase / waiting / cancelStart），
-- LAN 主机那两条分支交给 deps.start 自己处理（见契约）。
function PH.now()
  local ok, t = pcall(os.time)
  if ok and type(t) == 'number' then return t end
end

function PH.clock(s)
  s = math.floor(s or 0)
  return string.format('%d:%02d', math.floor(s / 60), s % 60)
end

function PH.elapsed(st, t)
  local sc = st.sc
  if not sc then return 0 end
  if t == nil then t = PH.now() end
  if t and sc.t0 then return math.max(0, t - sc.t0) end
  return math.floor((PH.ticks - (sc.n0 or 0)) / 5)     -- 没有时钟就按 tick（约 5 次/秒）
end

function PH.phase(st)
  local d = st.deps
  if type(d.startPhase) == 'function' then
    local ok, v = pcall(d.startPhase)
    if ok and type(v) == 'table' then return v end
  end
  return nil
end

function PH.inMatch(st)
  local d = st.deps
  if type(d.inMatch) == 'function' then
    local ok, v = pcall(d.inMatch)
    if ok then return v and true or false end
  end
  return false
end

function PH.startLook(st, elapsed)
  local sc = st.sc
  if sc then
    local s = elapsed or PH.elapsed(st)
    if sc.clockS ~= s or sc.clockLabel ~= sc.label then
      sc.clockS, sc.clockLabel = s, sc.label
      sc.clockLine = sc.label .. '  ' .. PH.clock(s)
    end
    return PH.SC_GREY, '取 消', sc.canCancel and 0xFFFFFF or 0x8C8C8C,
           sc.clockLine, PH.HILITE
  end
  if st.waitHost then
    if st.waitLineHost ~= st.waitHost then
      st.waitLineHost = st.waitHost
      st.waitLine = '房主: ' .. tostring(st.waitHost)
    end
    return PH.SC_WAIT, '等 待 房 主', 0xAAAAAA, st.waitLine, 0x8C8C8C
  end
  return nil
end

-- 老外 scDraw（2339-2352）
function PH.startDraw(st, elapsed)
  local el = st.startEl
  if not el then return end
  local fill, big, bigC, line, lineC = PH.startLook(st, elapsed)
  fill = fill or PH.ACCENT
  big = big or '开 始 对 局'
  bigC = bigC or PH.DARK
  line = line or '离线  |  带人机'
  lineC = lineC or PH.SUB
  if el.sigFill == fill and el.sigBig == big and el.sigBigC == bigC
     and el.sigLine == line and el.sigLineC == lineC then return end
  el.sigFill, el.sigBig, el.sigBigC = fill, big, bigC
  el.sigLine, el.sigLineC = line, lineC
  pcall(el.f.SetRGBFromInt, el.f, fill)
  pcall(el.t.SetRGBFromInt, el.t, bigC)
  if el.s then
    pcall(el.t.setText, el.t, big)
    pcall(el.s.setText, el.s, line)
    pcall(el.s.SetRGBFromInt, el.s, lineC)
  end
end

function PH.startEnd(st, what, why)
  st.sc = nil
  PH.hint(st, '开局' .. tostring(what) .. '：' .. tostring(why))
  PH.startDraw(st)
end

-- 老外 scCancel（2364-2376）
function PH.cancel(st, why)
  local sc = st.sc
  if not sc then return false end
  local ph = PH.phase(st)
  if ph and ph.started then sc.canCancel = false end
  if not sc.canCancel then
    PH.hint(st, '已经开始载入地图，无法取消')
    return false
  end
  local d = st.deps
  local ok, r = false, false
  if type(d.cancelStart) == 'function' then ok, r = pcall(d.cancelStart) end
  PH.startEnd(st, '已取消', tostring(why) .. ((ok and r) and '' or '，没有可停止的'))
  return true
end

-- 老外 scPress（2382-2426）
function PH.startPress(st)
  if st.pressTick and PH.ticks - st.pressTick < 1 then return end   -- 一次按下收两个事件（触摸）
  st.pressTick = PH.ticks
  if st.waitHost then
    PH.hint(st, '在别人的大厅里，由房主开始（房主: ' .. tostring(st.waitHost) .. '）')
    return
  end
  if st.sc then PH.cancel(st, '再次按下') return end
  local d = st.deps
  if type(d.start) ~= 'function' then PH.unwired(st, 'start') return end
  local sc = { t0 = PH.now(), n0 = PH.ticks, tLabel = 0, canCancel = true, label = '准备大厅' }
  sc.map = select(1, PH.summary(st))
  st.sc = sc
  local ok, r = pcall(d.start)
  if st.sc ~= sc then return end
  if not ok then PH.startEnd(st, '失败', '调用出错 ' .. tostring(r)) return end
  if r == 'guest' then PH.startEnd(st, '失败', '在别人的大厅里，由房主开始') return end
  if r == 'opened' or r == nil then
    -- 只打开了页面 / 没有真的进入开局：按没开始处理，START MATCH 还在
    st.sc = nil
    PH.startDraw(st)
    return
  end
  local ph = PH.phase(st)
  if not ph or ph.phase == 'idle' then
    PH.startEnd(st, '失败', '对局没有开始：选择无效或地图没装')
    return
  end
  PH.hint(st, '')
  PH.startDraw(st)
end

-- 老外 scTick（2438-2505）：阶段 / 读秒 / 客人态 / 离开页面 / 超时
function PH.startTick(st)
  if PH.ticks % 5 == 0 then
    local d = st.deps
    local w = nil
    if type(d.waiting) == 'function' then
      local ok, v = pcall(d.waiting)
      if ok and v then w = tostring(v) end
    end
    if w == '' then w = nil end
    if w ~= st.waitHost then
      st.waitHost = w
      st.waitLineHost = nil
      if not st.sc then PH.startDraw(st) end
    end
  end
  local sc = st.sc
  if not sc then
    PH.startDraw(st)
    return
  end
  if PH.inMatch(st) then PH.startEnd(st, '完成', '已进入对局') return end
  local ph = PH.phase(st)
  if ph and ph.error then
    if type(st.deps.cancelStart) == 'function' then pcall(st.deps.cancelStart) end
    PH.startEnd(st, '失败', '错误 ' .. tostring(ph.error))
    return
  end
  local label, can = sc.label, sc.canCancel
  local p = ph and ph.phase or 'idle'
  local started = ph and ph.started
  if started or p == 'loading' then
    if sc.mapTxtVal ~= (sc.map or '?') then
      sc.mapTxtVal = sc.map or '?'
      sc.mapTxt = '载入地图: ' .. tostring(sc.map or '?')
    end
  end
  if started then
    label, can = sc.mapTxt, false
  elseif p == 'hosting' then
    label = '准备大厅'
  elseif p == 'loading' then
    label = sc.mapTxt
  elseif p == 'idle' then
    PH.startEnd(st, '失败', '开局回到空闲状态')
    return
  else
    label = '创建对局'
  end
  local elapsed = PH.elapsed(st)
  if label ~= sc.label then
    sc.label = label
    sc.tLabel = elapsed
  end
  sc.canCancel = can
  -- 离开大厅 / 打开了别的页面：还能取消就取消，否则让开局继续（老外 away 分支）
  local d = st.deps
  local away = false
  if type(d.pageOpen) == 'function' then
    local ok, v = pcall(d.pageOpen)
    if ok and v then away = true end
  end
  if away then
    if not (can and PH.cancel(st, '打开了别的页面')) then
      PH.startEnd(st, '结束', '打开了别的页面，开局继续')
    end
    return
  end
  local limit = can and 60 or 120
  if elapsed - (sc.tLabel or 0) >= limit then
    if type(d.cancelStart) == 'function' then pcall(d.cancelStart) end
    PH.startEnd(st, '失败', '超过 ' .. limit .. ' 秒没有进展：' .. label)
    return
  end
  PH.startDraw(st, elapsed)
end

-- ---------------------------------------------------------------- 手柄导航（hub 一屏）
-- 来源：otherwzm gfx.lua:426-434（navAdd）/ 512-556（焦点框与移动）/ 557-578（按键分派）。
-- 字母由 src/js/pad_nav.js 从 Android 的 onKeyDown/onKeyUp 采集后写进 __labPadSeq /
-- __labPadEv（环形 24 字母，与上游 cfg.pad_nav_seq / cfg.pad_nav_ev 同一协议）；本文件
-- 不注册任何引擎输入钩子、不抢 LUI 事件，只在自己的根节点上画焦点框。
function PH.navAdd(root, id, x, y, w, h, action)
  local l = PH.navItems[root]
  if not l then l = {} PH.navItems[root] = l end
  for _, it in ipairs(l) do
    if it.id == id then it.x, it.y, it.w, it.h, it.action = x, y, w, h, action return end
  end
  l[#l + 1] = { id = id, x = x, y = y, w = w, h = h, action = action }
end

-- 焦点默认落在 START MATCH（上游 navCurrent 对 hub 的同一条规则），其它情况取第一个。
function PH.navCurrent(root)
  local l = PH.navItems[root] or {}
  if #l == 0 then return nil, l end
  local want = PH.navFocus.hub
  for _, it in ipairs(l) do if it.id == want then return it, l end end
  local def = l[1]
  for _, it in ipairs(l) do if it.id == 'WZMPcStart' then def = it end end
  PH.navFocus.hub = def.id
  return def, l
end

function PH.navFind(root, id)
  for _, it in ipairs(PH.navItems[root] or {}) do if it.id == id then return it end end
end

-- 上游 navRing：四条 4px 边围住当前项；只在焦点变化时重画（不在每拍路径上）。
function PH.navDraw(it)
  local root = PH.cur and PH.cur.root
  if not root or not it then return end
  local r = PH.navRingFor == root and PH.navRingEl
  if not r then
    r = fullscreen()
    r.bars = {}
    for i = 1, 4 do
      local e = LUI.UIImage.new()
      e:SetRGBFromInt(PH.ACCENT)
      r.bars[i] = e
      r:addElement(e)
    end
    PH.navRingEl, PH.navRingFor = r, root
    root:addElement(r)
  end
  local t = 4
  local x, y, w, h = it.x - t, it.y - t, it.w + 2 * t, it.h + 2 * t
  local b1, b2, b3, b4 = r.bars[1], r.bars[2], r.bars[3], r.bars[4]
  b1:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + t))
  b2:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + h - t), px(y + h))
  b3:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + t), px(y), px(y + h))
  b4:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x + w - t), px(x + w), px(y), px(y + h))
  PH.navShown = true
  PH.navFocus.hub = it.id
end

-- 上游 navMove：同列优先 + 跨轴惩罚；上下够不着时放宽到任意行（顶部 tab 那一排）。
function PH.navMove(cur, l, dx, dy, wide)
  local cx, cy = cur.x + cur.w / 2, cur.y + cur.h / 2
  local best, bs
  for _, it in ipairs(l) do
    if it ~= cur then
      local ix, iy = it.x + it.w / 2, it.y + it.h / 2
      local along = (ix - cx) * dx + (iy - cy) * dy
      local ov, perp
      if dx ~= 0 then
        ov = math.min(it.y + it.h, cur.y + cur.h) - math.max(it.y, cur.y)
        perp = math.abs(iy - cy)
      else
        ov = math.min(it.x + it.w, cur.x + cur.w) - math.max(it.x, cur.x)
        perp = math.abs(ix - cx)
      end
      local inCone = wide or dy ~= 0 or ov > 0
      if ov > 0 then perp = perp * 0.1 end
      if along > 8 and inCone then
        local sc = along + perp * 3
        if not bs or sc < bs then best, bs = it, sc end
      end
    end
  end
  if not best and dy ~= 0 and not wide then return PH.navMove(cur, l, dx, dy, true) end
  return best
end

-- 上游 navEvent 的 hub 分支（561-578）：A 触发 / B 取消开局 / Start 开局 /
-- X·T 切阵营 / Y 开画质 / LB·RB 切主 tab（1=大厅，2/3/4=武器/干员/兵营）。
function PH.navKey(k)
  -- 子页（干员等）先拿键：返回 true 表示本页吃掉，不能再按 hub 的动作执行。
  if type(PH.loadoutsEvent) == 'function' and PH.loadoutsEvent(k) then return end
  if type(PH.opsEvent) == 'function' and PH.opsEvent(k) then return end
  if type(PH.barracksEvent) == 'function' and PH.barracksEvent(k) then return end
  local st = PH.cur
  if not st or not st.root then return end
  local root = st.root
  if k == 'A' then
    local cur = PH.navCurrent(root)
    if cur and cur.action then
      local ok, e = pcall(cur.action)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'pchub-nav:' .. tostring(e)) end
    end
    return
  end
  if k == 'B' then
    if st.sc then pcall(PH.cancel, st, '手柄 B') end
    return
  end
  if k == 'S' then pcall(PH.startPress, st) return end
  if k == 'X' or k == 'T' then
    if PH.section(st) ~= 'wz' then pcall(PH.sideSet, st, 1 - PH.side(st)) end
    return
  end
  if k == 'Y' then
    local it = PH.navFind(root, 'WZMPcGraphics')
    if it and it.action then pcall(it.action) end
    return
  end
  if k == 'L' or k == 'R' then
    local n = 1 + (k == 'R' and 1 or -1)
    local a = (n >= 2 and n <= 4 and st.tabActs) and st.tabActs[n] or nil
    if a then pcall(a) end
    return
  end
  local d = PH.NAVDIR[k]
  if not d then return end
  local cur, l = PH.navCurrent(root)
  if not cur then return end
  local nx = PH.navMove(cur, l, d[1], d[2])
  if nx then PH.navDraw(nx) end
end

-- 每拍消费 JS 推来的字母。刚打开的那一拍只对齐 seq：打开前缓冲的字母不回放。
function PH.navTick(st)
  if rawget(_G, '__labPadWant') ~= 1 then rawset(_G, '__labPadWant', 1) end
  local seq = tonumber(rawget(_G, '__labPadSeq')) or 0
  if not PH.navOn then PH.navOn = true PH.navSeq = seq return end
  local last = PH.navSeq or 0
  if seq < last then PH.navSeq = seq return end
  if seq == last then return end
  local ev = tostring(rawget(_G, '__labPadEv') or '')
  local first = seq - #ev + 1
  for s = math.max(last + 1, first), seq do
    local c = ev:sub(s - first + 1, s - first + 1)
    if c ~= '' then PH.navKey(c) end
  end
  PH.navSeq = seq
end

-- 只清状态，不碰元素（旧树可能已被引擎销毁）。
function PH.navForget()
  PH.navOn, PH.navSeq, PH.navShown = false, nil, false
  PH.navFocus.hub = nil
  PH.navRingEl, PH.navRingFor = nil, nil
  rawset(_G, '__labPadWant', 0)
end

-- 正常关闭：先摘焦点环再清状态（调用点在 RemoveFromParent 之前）。
function PH.navOff()
  local r = PH.navRingEl
  if r then pcall(r.RemoveFromParent, r) end
  PH.navForget()
end
-- ---------------------------------------------------------------- 每拍刷新
-- 老外 G.pcHub 的更新分支（2511-2535）+ scTick。由 lab_boot 在大厅泵里调 M.pcHubTick()。
function PH.tick(menu)
  local st = PH.cur
  PH.ticks = PH.ticks + 1
  if not st then return false end
  if not st.root then PH.cur = nil return false end
  -- 传进来的菜单不是我们建的那一个 = 旧菜单已被引擎销毁：只丢引用，绝不碰旧控件
  if menu ~= nil and st.menu ~= menu then PH.cur = nil return false end
  -- 全屏子页盖住 hub 时不再每拍重建摘要/查表，只把已消费的手柄键转给子页。
  if (type(M.pcOpsIsOpen) == 'function' and M.pcOpsIsOpen())
     or (type(M.pcLoadoutsIsOpen) == 'function' and M.pcLoadoutsIsOpen())
     or (type(M.pcBarracksIsOpen) == 'function' and M.pcBarracksIsOpen()) then
    PH.navTick(st)
    return true
  end
  local t5 = PH.ticks % 5 == 0
  if t5 then
    -- 旧树被引擎销毁时 getParent() 就是 nil。只丢我们自己的引用不够：泵按
    -- menu.__labPcHub 判断「这棵树建过」，不清它就会每拍空转、大厅永远空白。
    local okp, par = pcall(st.root.getParent, st.root)
    if okp and par == nil then
      PH.cur = nil
      PH.navForget()        -- 旧树已经没了：只清状态，不碰元素
      pcall(rawset, st.menu, '__labPcHub', nil)
      return false
    end
    -- 引擎回大厅后会重建 hub 的部分原生部件，新对象没有我们的 pin，会直接盖在 PC hub 上
    -- （上游每拍 pcHubHide / 每帧 fsKeepHidden 就是治这个，gfx:6067-6079）。PH.hubHide 幂等
    -- （PH.pin 见过就早退），11 个对象的代价可以忽略；放在存活检查之后。
    PH.hubHide(st.menu, st.deps)
  end
  -- 背景图 / 干员半身像（老外 2513-2516）
  if st.bg then
    local a = PH.menuBg(st) and 1 or 0
    if st.bgA ~= a then
      st.bgA = a
      pcall(st.bg.SetAlpha, st.bg, a)
      if st.torso then pcall(st.torso.SetAlpha, st.torso, a) end
    end
  end
  -- 同一拍的 side/section 只问一次 deps：摘要、半身像和阵营卡共用这次结果。
  local d = st.deps
  local lab = d.lab
  local side = PH.side(st)
  local sec = PH.section(st)
  if st.torso and st.bgA == 1 and t5 then
    local m = PH.torsoName(lab, side)
    if m and m ~= st.torsoM then
      st.torsoM = m
      pcall(function() st.torso:setImage(RegisterMaterial(m)) end)
    end
  end
  -- 左列摘要（老外 2517-2518）
  local m1, m2, m3 = PH.summary(st, side)
  local guest = PH.guest(st)
  local r4 = guest and '由 房 主 设 定' or PH.rules(st)
  if m1 ~= st.lastMap then st.lastMap = m1 if st.mapText then pcall(st.mapText.setText, st.mapText, m1) end end
  if m2 ~= st.lastMode then st.lastMode = m2 if st.modeText then pcall(st.modeText.setText, st.modeText, m2) end end
  if m3 ~= st.lastBots then st.lastBots = m3 if st.botsText then pcall(st.botsText.setText, st.botsText, m3) end end
  if r4 ~= st.lastRules then st.lastRules = r4 if st.rulesText then pcall(st.rulesText.setText, st.rulesText, r4) end end
  -- 小标题：客人的大厅由房主设定（老外 pcPlayHdrV）
  local hdr = guest and '由 房 主 设 定' or '多 人 对 战'
  if hdr ~= st.hdrText then st.hdrText = hdr if st.hdrEl then pcall(st.hdrEl.setText, st.hdrEl, hdr) end end
  -- 地图图（老外 2519-2524）
  local ref = lab and lab.selectedMap
  if ref and ref ~= st.mapRef then
    st.mapRef = ref
    PH.setMapImage(st, ref)
  end
  -- 玩家名（老外 2525）：先按原值比对，没变就不每次再做一次 upper 分配。
  local rawNm = PH.name(st)
  local nm = st.nameUpper
  if rawNm ~= st.nameRaw then
    st.nameRaw = rawNm
    nm = string.upper(rawNm)
    st.nameUpper = nm
  end
  if nm ~= st.nameLast then st.nameLast = nm if st.nameText then pcall(st.nameText.setText, st.nameText, nm) end end
  -- 分区标题（老外 2528-2529）
  local sl = PH.sectionTextFor(sec)
  if sl ~= st.secLast then st.secLast = sl if st.secText then pcall(st.secText.setText, st.secText, sl) end end
  -- 每次启动只问一次分区（老外 2530-2532）：deps.needSection() 为真时开一次
  if not st.secAsked and type(d.needSection) == 'function' then
    local ok, need = pcall(d.needSection)
    if ok and need then
      st.secAsked = true
      PH.act(st, 'openSection')
    end
  end
  -- 阵营卡（老外 2533）
  if st.sideShown ~= side or st.sideSec ~= (sec or '') then
    PH.drawSide(st, side)
  end
  if t5 then PH.drawLobby(st) end
  if PH.ticks > 12 and PH.ticks % 12 == 0 then pcall(M.pumpBotBlueprints) end
  PH.startTick(st)
  PH.navTick(st)          -- 消费手柄字母（JS 只在 __labPadWant=1 时推送）
  return true
end

function PH.setMapImage(st, ref)
  local h = st.mapHolder
  if not h then return end
  local c = h:getFirstChild()
  while c do
    local nx = c:getNextSibling()
    pcall(c.RemoveFromParent, c)
    c = nx
  end
  st.mapImg = PH.mapImage(h, ref, -930, -380, 480, 170)
end

-- ---------------------------------------------------------------- 构建
-- 老外 G.pcHub 的构建段（2536-2653）
function PH.build(menu, deps)
  if not menu then return nil end
  if type(deps) ~= 'table' or type(deps.lab) ~= 'table' then return nil end
  local L = menu.MobileMainHubLayout
  if not L then return nil end
  PH.unhub(menu)                              -- 同一个菜单重建：先拆旧的（还 alpha / 输入）；换了菜单只丢引用
  PH.guestTick, PH.guestCache = nil, nil      -- 换了 deps：客人态缓存必须作废（同一拍内可能重建）
  PH.torsoCache = nil                         -- OPERATOR 也可能换了表，半身像缓存一并失效
  PH.navRingEl, PH.navRingFor = nil, nil      -- 新根：旧焦点环属于旧树，直接丢引用
  PH.navOn, PH.navSeq, PH.navShown = false, nil, false
  PH.navFocus.hub = nil
  local st = { menu = menu, deps = deps, side = 0 }

  PH.hubHide(menu, deps)                      -- 老外第一步：pcHubHide（2510）

  local o = fullscreen()
  o.id = 'WZMPcHub'

  -- 背景图 + 干员半身像（老外 2543-2550）
  local bg = LUI.UIImage.new()
  bg:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  pcall(function() bg:setImage(RegisterMaterial('loading_mp_generic_bg')) end)
  st.bgA = PH.menuBg(st) and 1 or 0
  bg:SetAlpha(st.bgA)
  o:addElement(bg)
  st.bg = bg
  local torso = LUI.UIImage.new()
  torso:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(-380), px(420), px(-450), px(540))
  st.torsoM = PH.torsoName(deps.lab, PH.side(st))
  if st.torsoM then pcall(function() torso:setImage(RegisterMaterial(st.torsoM)) end) end
  torso:SetAlpha(st.bgA)
  o:addElement(torso)
  st.torso = torso

  -- 顶栏（老外 2552）
  PH.rect(o, -1200, -540, 2400, 86, 0x0B0A0A, 0.88)
  PH.rect(o, -1200, -456, 2400, 4, PH.ACCENT, 1)
  local sectxt = PH.sectionText(st)
  st.secText = PH.text(o, sectxt, -930, -515, 560, 36, 30, PH.ACCENT)
  st.secLast = sectxt
  PH.hit(o, 'WZMPcSection', -930, -536, 420, 80, function() PH.act(st, 'openSection') end)

  -- 居中 4 个 tab（老外 2555-2566）：PLAY / WEAPONS / OPERATORS / BARRACKS
  local tabs = {
    { '对战', nil },
    { '武器', function() PH.act(st, 'openGear', 'gear') end },
    { '干员', function() PH.act(st, 'openOperators', 'operators') end },
    { '兵营', function() PH.act(st, 'openBarracks', 'barracks') end },
  }
  local tw = 18 * (#tabs - 1)
  for i = 1, #tabs do tw = tw + PH.TABW[i] end
  local x = -math.floor(tw / 2)
  for i, t in ipairs(tabs) do
    local w = PH.TABW[i]
    PH.text(o, t[1], x, -514, w, 34, 28, i == 1 and 0xFFFFFF or PH.GREY, LUI.Alignment.Center)
    if i == 1 then PH.rect(o, x + 10, -462, w - 20, 5, PH.ACCENT, 1) end
    if t[2] then PH.hit(o, 'WZMPcTab' .. i, x, -536, w, 80, t[2]) end
    x = x + w + 18
  end
  st.tabActs = { false, tabs[2][2], tabs[3][2], tabs[4][2] }

  -- 顶栏右：玩家名（老外 2567-2570）
  local rawName = PH.name(st)
  local upperName = string.upper(rawName)
  st.nameText = PH.text(o, upperName, 530, -514, 400, 34, 26)
  st.nameLast = upperName
  st.nameRaw, st.nameUpper = rawName, upperName

  -- 左下：SETTINGS / GRAPHICS(Android) · PC SETTINGS / F10（老外 2572-2575）
  PH.rect(o, -930, 400, 236, 70, PH.PANEL, 0.92)
  PH.text(o, '游戏设置', -930, 418, 236, 32, 26)
  PH.hit(o, 'WZMPcSettings', -930, 400, 236, 70, function() PH.act(st, 'openNativeSettings', 'settings') end)
  PH.rect(o, -686, 400, 236, 70, PH.PANEL, 0.92)
  PH.text(o, PH.android(st) and '高级选项' or 'PC 设 置', -686, 410, 236, 30, 24)
  PH.text(o, PH.android(st) and '' or 'F10', -686, 440, 236, 22, 17, PH.GREY)   -- 原文：Android 没有这一行
  PH.hit(o, 'WZMPcGraphics', -686, 400, 236, 70, function() PH.act(st, 'openCfg') end)

  -- 左列：小标题 + 地图卡 + 模式 / 人机 / 规则 / 配装 / 在线（老外 2577-2604）
  st.hdrEl = PH.text(o, '多 人 对 战', -930, -418, 480, 30, 26, PH.ACCENT)
  st.hdrText = '多 人 对 战'
  local m1, m2, m3 = PH.summary(st)
  PH.rect(o, -930, -380, 480, 170, PH.PANEL, 0.95)      -- 地图图没到之前的底
  st.mapHolder = fullscreen()
  o:addElement(st.mapHolder)
  st.mapRef = nil
  PH.rect(o, -930, -262, 480, 52, 0x000000, 0.7)
  PH.rect(o, -930, -380, 6, 170, PH.ACCENT, 1)
  PH.text(o, '地 图', -905, -372, 200, 24, 18, PH.HILITE)
  st.mapText = PH.text(o, m1, -905, -256, 440, 44, 40)
  PH.hit(o, 'WZMPcMap', -930, -380, 480, 170, function() PH.act(st, 'openTab', nil, 'map') end)

  PH.rect(o, -930, -200, 480, 80, PH.PANEL, 0.92)
  PH.text(o, '模 式', -905, -192, 200, 22, 18, PH.GREY)
  st.modeText = PH.text(o, m2, -905, -166, 440, 36, 30)
  PH.hit(o, 'WZMPcModeSel', -930, -200, 480, 80, function() PH.act(st, 'openTab', nil, 'mode') end)

  PH.rect(o, -930, -110, 480, 80, PH.PANEL, 0.92)
  PH.text(o, '人 机', -905, -102, 200, 22, 18, PH.GREY)
  st.botsText = PH.text(o, m3, -905, -74, 440, 32, 24)
  PH.hit(o, 'WZMPcBots', -930, -110, 480, 80, function() PH.act(st, 'openTab', nil, 'bots') end)

  PH.rect(o, -930, -20, 480, 80, PH.PANEL, 0.92)
  PH.text(o, '规 则', -905, -12, 200, 22, 18, PH.GREY)
  st.rulesText = PH.text(o, PH.rules(st), -905, 14, 440, 30, 24)
  PH.hit(o, 'WZMPcRules', -930, -20, 480, 80, function() PH.act(st, 'openTab', nil, 'rules') end)

  PH.rect(o, -930, 70, 480, 80, PH.PANEL, 0.92)
  PH.text(o, '配 装', -905, 78, 440, 36, 30)
  PH.text(o, '配装、武器与干员', -905, 118, 440, 22, 17, PH.GREY)
  PH.hit(o, 'WZMPcGear', -930, 70, 480, 80, function() PH.act(st, 'openGear', 'gear') end)

  -- 底部双入口：保留联机，同时把被原生脚本藏掉的通行证位改成可见的「靶场」。
  PH.rect(o, -930, 190, 240, 80, PH.PANEL, 0.92)
  PH.rect(o, -930, 190, 6, 80, PH.ACCENT, 1)
  PH.text(o, '在 线', -918, 198, 216, 36, 28)
  PH.text(o, '联机大厅 · 加入/IP', -918, 238, 224, 22, 15, PH.GREY)
  PH.rect(o, -684, 190, 234, 80, PH.PANEL, 0.92)
  PH.rect(o, -684, 190, 6, 80, 0xE0A23A, 1)
  PH.text(o, '靶 场', -670, 198, 204, 36, 28, 0xFFD37A)
  PH.text(o, '实弹训练 · 当前配装', -670, 238, 214, 22, 15, PH.GREY)
  -- 在线卡中心距 START 更近，保留旧手柄“上键从 START 到联机”的约定；视觉上靶场在右。
  PH.hit(o, 'WZMPcRange', -684, 190, 234, 80, function() PH.act(st, 'openRange') end)
  PH.hit(o, 'WZMPcLan', -930, 190, 240, 80, function() PH.act(st, 'openLan', 'lan') end)

  -- START MATCH（老外 2605-2636）
  st.startEl = {
    f = PH.rect(o, -930, 280, 480, 110, PH.ACCENT, 1),
    t = PH.text(o, '开 始 对 局', -930, 298, 480, 50, 46, PH.DARK),
    s = PH.text(o, '离线  |  带人机', -930, 352, 480, 26, 20, PH.SUB),
  }
  PH.hit(o, 'WZMPcStart', -930, 280, 480, 110, function() PH.startPress(st) end)

  -- 右上阵营卡（老外 2637-2647）
  st.sideLbl = PH.text(o, '你 的 阵 营', 480, -422, 250, 28, 24, PH.ACCENT)
  st.sideHint = PH.text(o, '', 650, -420, 280, 26, 18, PH.GREY)
  st.sideEl = {}
  for s = 0, 1 do
    local sx = 480 + s * 227
    local f = PH.rect(o, sx, -390, 223, 66, PH.PANEL, 0.95)
    local t = PH.text(o, PH.SIDES[s], sx, -374, 223, 36, 30)
    st.sideEl[s] = { f = f, t = t }
    PH.hit(o, 'WZMPcSide' .. s, sx, -390, 223, 66, function()
      if PH.section(st) == 'wz' then return end
      if PH.side(st) ~= s then PH.sideSet(st, s) end
    end)
  end

  -- LOBBY 列表容器（老外 2649-2650）
  st.lobbyHolder = fullscreen()
  o:addElement(st.lobbyHolder)
  st.lobbySnap = nil

  -- 底部提示行：只在「未接线 / 开局失败」时出现（老外把这类信息写 G.log，我们没有 log）
  st.hintEl = PH.text(o, '', -400, 478, 800, 24, 18, PH.HINTCOL, LUI.Alignment.Center)

  st.lastMap, st.lastMode, st.lastBots = m1, m2, m3
  st.lastRules = PH.guest(st) and '由 房 主 设 定' or PH.rules(st)
  st.root = o
  PH.cur = st
  menu:addElement(o)
  PH.drawSide(st)
  PH.drawLobby(st)
  PH.startDraw(st)
  -- 地图图（老外第一次进来时下一拍照 2520；这里直接画，省一拍）
  if st.deps.lab.selectedMap then
    st.mapRef = st.deps.lab.selectedMap
    PH.setMapImage(st, st.mapRef)
  end
  return o
end

-- 老外 G.pcUnhub（2244-2264）
function PH.unhub(menu)
  local st = PH.cur
  PH.cur = nil
  PH.navOff()                 -- 焦点环是 root 的子节点：必须在 RemoveFromParent 之前摘
  PH.guestTick, PH.guestCache = nil, nil
  if not st then return end
  st.sc = nil
  -- 换了菜单 = 旧树已经被引擎销毁：只丢引用，绝不碰旧控件（SetAlpha 对已释放元素是原生空指针）
  if menu ~= nil and st.menu ~= menu then return end
  local o = st.root
  if o then pcall(function() o:RemoveFromParent() end) end
  local L = st.menu and st.menu.MobileMainHubLayout
  -- 还原值 = 手机版大厅各部件正常的 alpha：SeasonGlow 0.4 / Glow 0.6，其余 1
  -- （与上游 pcUnhubFix 的默认表一致，gfx:6057-6058）。
  local ws = {}
  local function add(w, a) if w then ws[#ws + 1] = { w, a } end end
  add(L and L.MobilePlayPanel, 1)
  add(L and L.MobileMainHubBottomLeftMenuStack, 1)
  add(L and L.HeaderRight, 1)
  add(L and L.HeaderLeft, 1)
  add(L and L.TopoSeasonHeader, 1)
  add(L and L.MatchSummaryBtn, 1)
  add(L and L.SeasonGlow, 0.4)
  add(L and L.Glow, 0.6)
  add(L and L.MatchmakingBanner, 1)
  add(st.menu and st.menu.MobileEventCountdownPanel, 1)
  add(st.menu and st.menu.PleaseWait, 1)
  for i = 1, #ws do PH.unpin(ws[i][1], ws[i][2]) end
end

-- ---------------------------------------------------------------- deps 的数据面
-- 为什么放这里而不是 lab_boot：泵是拼装体里最该瘦的一段（tests/python/test_pump_queue.py
-- 钉着 540 行上限），而下面这些动作都要扫 activeParty / CONDITIONS。lab_boot 只在建 hub 时
-- 调一次 M.pcHubDeps({lab=lab,lanRole=lanRoomRole,openPage=openPageTab}) 并把结果并进 deps；
-- 返回 nil 时 deps 保持原样，PH 按「未接」降级（不静默 no-op）。
-- 数据源与 boot_gate.lua:138-162 的 lanRoomRoster 同源（只读 alwaysLoaded.activeParty），
-- 上游对应 lobbyMembers（gfx.lua:2260-2289）：人机（32 位 xuid）必须过滤，否则上一局的人机会留在列表里。
function PH.hubDeps(env)
  local lab = (env and env.lab) or nil
  local roleOf = (env and env.lanRole) or nil
  local openPage = (env and env.openPage) or nil
  if type(roleOf) ~= 'function' then roleOf = function() return 'solo', 0 end end
  -- 18 个成员路径前缀只拼一次；成员表/条目复用同一批对象（调用方只在当拍读）。
  local prefix = {}
  for i = 0, 17 do prefix[i] = 'alwaysLoaded.activeParty.members.' .. i .. '.' end
  local out = {}
  local function memberCount()
    return tonumber(Lobby.GetCurrentNumLobbyMembers(0)) or 0
  end
  local function readMember(i)
    local ds = LUI.DataSourceInGlobalModel
    local p = prefix[i]
    local name = ds.new(p .. 'gamertag'):GetValue(0)
    local idx = tonumber(ds.new(p .. 'memberIndex'):GetValue(0))
    local mine = ds.new(p .. 'isMyPlayer'):GetValue(0)
    local xuid = tonumber(ds.new(p .. 'xuid'):GetValue(0))
    return name, idx, mine, xuid
  end
  local function members()
    local okn, vn = pcall(memberCount)
    local n = okn and tonumber(vn) or 0
    local k = 0
    for i = 0, math.min(n, 18) - 1 do
      local ok, name, idx, mine, xuid = pcall(readMember, i)
      if ok then
        name = tostring(name or ''):gsub('%(.*$', '')
        if xuid and xuid < 4294967296 then name = '' end
        if name ~= '' and not name:find('xhash', 1, true) and name:sub(1, 1) ~= '@' then
          k = k + 1
          local e = out[k]
          if not e then e = {} out[k] = e end
          e.name, e.host, e.me = name, (idx == 0), (mine == true or mine == 1)
          e.side = (tonumber(lab and lab.side) == 1) and 1 or 0
        end
      end
    end
    for j = k + 1, #out do out[j] = nil end
    return out
  end
  local function readHost()
    local ds = LUI.DataSourceInGlobalModel
    for i = 0, 17 do
      local p = prefix[i]
      if tonumber(ds.new(p .. 'memberIndex'):GetValue(0)) == 0 then
        return tostring(ds.new(p .. 'gamertag'):GetValue(0) or ''):gsub('%(.*$', '')
      end
    end
    return nil
  end
  local function hostName()
    local ok, host = pcall(readHost)
    if not ok or host == nil or host == '' then host = '房主' end
    return host
  end
  return {
    section = function()
      local s = lab and lab.section
      if s == 'wz' or s == 'mp' then return s end
      return 'mp'      -- 本包没有「战区/多人」分区页：默认按多人（上游 SELECT GAME 页未搬）
    end,
    needSection = function() return false end,   -- 为真时 hub 会自己开 basic 页（PH.tick）
    lobby = members,
    lobbyRole = roleOf,
    waiting = function()
      local role, n = roleOf()
      if role ~= 'guest' or (tonumber(n) or 0) < 2 then return nil end
      return hostName()
    end,
    inMatch = function() return CONDITIONS.InGame() and true or false end,
    menuBg = function()
      local g = lab and lab.rendererOptions
      local v = 0
      if type(g) == 'table' then v = tonumber(g.menu_bg) or 0 end
      return v == 1     -- 设置里还没有 menu_bg 键时 = false = 上游默认（3D 场景）
    end,
    -- 占位：P3/P4 换成真正的 M.buildOperators / M.buildBarracks。现在落到现有页签，
    -- 不留「未接线: openOperators」红字（PH.act 在缺动作时会写 ProjectWZMPageError）。
    openOperators = function() if openPage then openPage('basic') end end,
    openBarracks = function() if openPage then openPage('match') end end,
  }
end

-- ============================================================================
-- 导出（M 是本 chunk 的模块表；lab_boot 通过 ProjectWZMPageModule 调这些）
-- ============================================================================
M.pcHubDeps = PH.hubDeps
M.buildHubPC = PH.build
M.pcHubTick = PH.tick
M.pcHubHide = PH.hubHide
M.partHidePcWidgets = PH.hubHide
M.hidePcWidgets = PH.hubHide
M.pcUnhub = function(menu) return PH.unhub(menu) end
M.pcTorsoName = PH.torsoName
M.pcSideUpdate = function() local st = PH.cur if st then PH.drawSide(st) end end
M.pcLobbyUpdate = function() local st = PH.cur if st then st.lobbySnap = nil PH.drawLobby(st) end end
M.pcHubStart = function() local st = PH.cur if st then PH.startPress(st) end end
M.pcHubCancel = function() local st = PH.cur if st then PH.cancel(st, '取消') end end
M.pcHubNavState = function()
  return { on = PH.navOn, seq = PH.navSeq, focus = PH.navFocus.hub, shown = PH.navShown,
           want = rawget(_G, '__labPadWant') }
end
M.pcHubTab = function(n)
  local st = PH.cur
  if not st or not st.tabActs then return end
  local a = st.tabActs[n]
  if a then a() end
end
M.pcHubSide = function(s) local st = PH.cur if st then PH.sideSet(st, s) end end
M.pcHubSideToggle = function() local st = PH.cur if st then PH.sideSet(st, 1 - PH.side(st)) end end

-- ============================================================================
-- 实弹训练靶场
-- 3.10 安卓包没有可加载的 mp_firingrange 独立区；用引擎自带小图 + 固定人机做独立实弹场地：
-- 临时替换本地选择为 0 友军 / 6 个固定靶，不改玩家存档与原选择，退出回大厅自动还原。
-- 武器沿用引擎当前多人配装（默认背包 1）；先在「武器/配装」选枪，再点此入口。
-- ============================================================================
function M.pcTrainingStop()
  local tr = rawget(_G, 'ProjectWZMTraining')
  if type(tr) ~= 'table' or not tr.active then return false end
  local G = _G
  if tr.origSel then rawset(_G, 'ProjectWZMLocalCustomization', tr.origSel) end
  if tr.origCombat then tr.origCombat.freezeBots = tr.oldFreeze end
  if tr.lab and type(tr.lab) == 'table' then tr.lab.pendingSettings = true end
  rawset(_G, 'ProjectWZMTraining', { active = false, stoppedAt = os.time() })
  return true
end
rawset(_G, 'ProjectWZMTrainingStop', M.pcTrainingStop)

function M.openTrainingRange(lab, launch)
  local G = _G
  local ms = rawget(_G, 'ProjectWZMMatchStart')
  if type(ms) == 'table' and ms.phase and ms.phase ~= 'idle' and ms.phase ~= 'error' then
    local st = PH.cur
    if st then PH.hint(st, '当前正在开局，请稍候再进入靶场') end
    return false
  end
  local tr0 = rawget(_G, 'ProjectWZMTraining')
  if type(tr0) == 'table' and tr0.active then M.pcTrainingStop() end
  local orig = rawget(_G, 'ProjectWZMLocalCustomization')
  if type(orig) ~= 'table' then return false end
  local maps = rawget(_G, 'ProjectWZMMPMaps') or MP_MAPS or {}
  local map = 'mp_mgl_slaughterhouse'
  local okMap = false
  for _, m in ipairs(maps) do if m.ref == map then okMap = true break end end
  if not okMap then for _, m in ipairs(maps) do if m.ref and m.ref ~= 'mp_mgl_nuketown' then map = m.ref okMap = true break end end end
  if not okMap then
    local st = PH.cur
    if st then PH.hint(st, '没有可用的内置训练地图') end
    return false
  end
  local origCombat = rawget(_G, 'ProjectWZMCombat') or lab.combat
  local oldFreeze = 0
  if type(origCombat) == 'table' then oldFreeze = tonumber(origCombat.freezeBots) or 0 else origCombat = nil end
  local tc = {}
  if type(origCombat) == 'table' then for k, v in pairs(origCombat) do tc[k] = v end end
  tc.god = 1; tc.dmg = 1; tc.fire = 1; tc.move = 1; tc.ammo = 3; tc.recoil = 1; tc.freezeBots = 1
  local sel = setmetatable({
    selectedMap = map, squadSize = 2, teamSize = 6, mpMode = 'war',
    friendlyBots = 0, enemyBots = 6, botDifficulty = 0, brDifficulty = 0,
    thirdPerson = false, side = tonumber(orig.side) or 1, sideRandom = false,
    combat = tc,
  }, { __index = orig })
  rawset(_G, 'ProjectWZMLocalCustomization', sel)
  rawset(_G, 'ProjectWZMCombat', tc)
  if type(origCombat) == 'table' then origCombat.freezeBots = 1 end
  if type(lab) == 'table' then lab.pendingSettings = true end
  local training = { active = true, map = map, loadout = 1, origSel = orig, origCombat = origCombat,
                     oldFreeze = oldFreeze, lab = lab, select = tc, startedAt = os.time() }
  rawset(_G, 'ProjectWZMTraining', training)
  if type(launch) == 'function' then launch() else M.pcHubStart() end
  local phase = type(ms) == 'table' and ms.phase or 'idle'
  if phase == 'idle' or phase == 'error' then
    M.pcTrainingStop()
    local st = PH.cur
    if st then PH.hint(st, '进入靶场失败，请确认当前在本地大厅且未处于联机房间') end
    return false
  end
  local st = PH.cur
  if st then PH.hint(st, '靶场（' .. map .. '） · 当前配装默认背包1 · 用暂停菜单离开回大厅') end
  return true
end

-- 手机原生大厅：把真实存在的 BattlepassButton 改成「靶场」并接上同一开局流程。
-- 只接管该控件的 button_action；原特遣队/通行证菜单不在离线包内，不改其它按钮。
function M.installRangeButton(menu, lab, openPage)
  if PH.cur or not menu then return end
  if rawget(_G, '__labMobileButtonsMenu') == menu then return end
  rawset(_G, '__labMobileButtonsMenu', menu)
  local L = menu.MobileMainHubLayout
  local play = L and L.MobilePlayPanel and L.MobilePlayPanel.MobilePlayButton
  local o = fullscreen()
  o.id = 'LabMobileLobbyButtons'
  local function openTab(tab)
    if type(openPage) == 'function' then openPage(tab) end
  end
  -- 独立自绘层：不改任何原生按钮的 handler/文字/子控件，原生 XP 徽章保持原样。
  -- 位置在大厅左下「装备」正上方，三枚按钮同一层，触摸走 LUI 自己的 button_action。
  PH.rect(o, -900, 88, 205, 58, PH.PANEL, 0.97)
  PH.rect(o, -900, 88, 5, 58, 0x6CB0FF, 1)
  PH.text(o, '选择模式', -876, 100, 178, 38, 27, 0xE8F2FF, LUI.Alignment.Center)
  PH.hit(o, 'LabMobileMode', -900, 88, 205, 58, function() openTab('basic') end)
  PH.rect(o, -685, 88, 205, 58, PH.PANEL, 0.97)
  PH.rect(o, -685, 88, 5, 58, 0xD0BCFF, 1)
  PH.text(o, '高级选项', -661, 100, 178, 38, 27, 0xF1E8FF, LUI.Alignment.Center)
  PH.hit(o, 'LabMobileAdv', -685, 88, 205, 58, function() openTab('adv') end)
  PH.rect(o, -900, 155, 420, 90, 0x2B2316, 0.97)
  PH.rect(o, -900, 155, 6, 90, 0xE0A23A, 1)
  PH.text(o, '实弹训练', -872, 162, 380, 43, 32, 0xFFD37A, LUI.Alignment.Left)
  PH.text(o, '本地对局演练 · 非官方靶场', -872, 207, 390, 26, 17, 0xD9C9A8, LUI.Alignment.Left)
  PH.hit(o, 'LabMobileRange', -900, 155, 420, 90, function()
    local function launch()
      if play then pcall(function() play:processEvent({ name = 'button_action', controller = 0, target = play }) end) end
    end
    M.openTrainingRange(lab, launch)
  end)
  menu:addElement(o)
end

-- 人机稀有蓝图名册：只在引擎自己的 WEAPON/LOOT 数据确实可枚举、可生成时启用。
-- 名册只送 JS 内存；任何 API 缺失/返回空都停止重试，人机仍走已证的多武器池，不影响开局。
function M.pumpBotBlueprints()
  local G = _G
  local done = rawget(_G, 'ProjectWZMBotBPState')
  if done then return end
  local W, L = rawget(_G, 'WEAPON'), rawget(_G, 'LOOT')
  if type(W) ~= 'table' or type(L) ~= 'table' or type(W.GenerateWeaponTableFromID) ~= 'function'
    or type(L.GetItemRefFromID) ~= 'function' then
    rawset(_G, 'ProjectWZMBotBPState', { ok = false, why = 'weapon/loot api unavailable' }); return
  end
  local tries = (rawget(_G, 'ProjectWZMBotBPTries') or 0) + 1
  rawset(_G, 'ProjectWZMBotBPTries', tries)
  local all = W.allLootMods
  if type(all) ~= 'table' or next(all) == nil then
    if type(W.PopulateLootMods) == 'function' then pcall(W.PopulateLootMods) end
    all = W.allLootMods
  end
  if type(all) ~= 'table' or next(all) == nil then
    if tries >= 12 then rawset(_G, 'ProjectWZMBotBPState', { ok = false, why = 'loot catalog not ready' }) end
    return
  end
  local hidden = { [67695] = true, [68446] = true, [67706] = true, [68438] = true, [67704] = true, [68641] = true, [66454] = true, [67708] = true }
  local ids, nid = {}, 0
  for _, list in pairs(all) do
    if type(list) == 'table' then
      for _, m in ipairs(list) do
        local wd = type(m) == 'table' and type(m.weaponData) == 'table' and m.weaponData
        local id = wd and tonumber(wd.lootID)
        local v = wd and type(m.variantData) == 'table' and tonumber(m.variantData.variantID) or 0
        if id and v ~= 0 and (wd.isAvailableforProject or hidden[id]) and not ids[id] then
          local okRef, ref = pcall(L.GetItemRefFromID, id)
          if okRef and type(ref) == 'string' and not ref:find('_dum%d*$') then ids[id] = true; nid = nid + 1 end
        end
      end
    end
  end
  if nid == 0 then
    if tries >= 12 then rawset(_G, 'ProjectWZMBotBPState', { ok = false, why = 'no available variant ids' }) end
    return
  end
  local allbp, rated = {}, {}
  for id in pairs(ids) do
    local okQ, q = pcall(L.GetItemQualityWithID, type(L.itemTypes) == 'table' and L.itemTypes.WEAPON or 2, id)
    q = okQ and tonumber(q) or -1
    local okT, t = pcall(W.GenerateWeaponTableFromID, 0, id)
    if okT and type(t) == 'table' and type(t.weapon) == 'string' then
      allbp[#allbp + 1] = { q = q, t = t }
      if q >= 0 and q <= 4 then rated[t.weapon] = true end
    end
  end
  local raw = {}
  for _, e in ipairs(allbp) do
    local q, t = e.q, e.t
    if (q >= 0 and q <= 4) or not rated[t.weapon] then
      if not t.weapon:find('_me_', 1, true) and tonumber(t.variantID) then
        local atts = {}
        if type(t.attachments) == 'table' then
          for _, a in pairs(t.attachments) do
            if type(a) == 'table' and type(a.ref) == 'string' and a.ref ~= '' and a.ref ~= 'none' then
              atts[#atts + 1] = a.ref .. (tonumber(a.variantID) and ('|' .. tonumber(a.variantID)) or '')
            end
          end
        end
        table.sort(atts)
        local s = t.weapon .. '_mp'
        for _, a in ipairs(atts) do s = s .. '+' .. a end
        s = s .. '+loot' .. tonumber(t.variantID)
        if #s < 318 and not s:find('[;:\n]') then raw[#raw + 1] = ((q >= 0 and q <= 4) and tostring(q) or 'u') .. s end
      end
    end
  end
  table.sort(raw)
  local chunks, cur, len = {}, {}, 0
  for _, e in ipairs(raw) do
    if len + #e > 8000 then chunks[#chunks + 1] = 'bots:bp=' .. table.concat(cur, ';'); cur = {}; len = 0 end
    cur[#cur + 1] = e; len = len + #e + 1
  end
  if #cur > 0 then chunks[#chunks + 1] = 'bots:bp=' .. table.concat(cur, ';') end
  local push = rawget(_G, 'ProjectWZMLabPushBotBP')
  if #chunks > 0 and type(push) == 'function' then
    for _, line in ipairs(chunks) do push(line) end
  end
  rawset(_G, 'ProjectWZMBotBPState', { ok = #chunks > 0, chunks = #chunks, entries = #raw, ids = nid })
end

-- ==================== part_pcops.lua ====================
-- ============================================================================
-- part_pcops.lua —— PC 版 OPERATORS 页（含 FINISHERS 子页）
-- ----------------------------------------------------------------------------
-- 来源：unpacked/reference/foreign-202612171155/gfx.lua（上游 202612171155）
--   opAll/opList/opList2/opGroups/wzSide   4024-4041   干员数据（按 superfaction 分组）
--   opSkins/opDefSkin/opNames0/opName/opCardImg/skinName   4042-4064
--   eqOp/eqSkin/equipOp/equipSkin          4065-4098   装备（写 OPERATOR + PLAYER_DATA.IO）
--   opShow/opPreview/G.opPrevTick/G.opClose 4105-4131   3D 预览与拆页
--   opBuild                                4139-4243   整页布局
--   G.opOpen                               4244-4255   入口
--   opExecs/execName/eqExec/equipExec/G.opFinOpen/opFinBuild 4260-4340 FINISHERS
--   opEvent                                4341-4378   页内按键（A/B/左/右/上/Y/LT/RT/LB/RB/滚轮）
--   tabBar                                 4002-4015   PLAY / WEAPONS / OPERATORS / BARRACKS
--   navAdd 的用法见 4233（焦点框跟页面自己的选择走，不是自由移动）
--
-- 为什么单独一个 part：page_source() 把本文件拼进 lab_page.lua 的同一个 chunk（return M
-- 之前），所以 px / fullscreen / C_* / M 直接用；part_pchub.lua 的 local PH 也在同一
-- chunk 里可见（**必须排在 part_pchub.lua 之后**，见 PCO.ph() 的说明）。
-- 约束：只新增一个 chunk 级 local（PCO），其余全部挂 PCO / PH / M —— Lua 5.1 每个函数
-- 200 个 local，拼装后已经 ~90 个（work/subagents/pcui-migration/count_locals.py）。
--
-- 写入语义照上游（不是新发明）：
--   * 装备干员 = OPERATOR.SetEquippedOperatorRef(0,side,ref) + 把 ref 写进
--     PLAYER_DATA.IO(0,3|4|6|7).customizationSetup.operators[side]，另一阵营槽保持原值
--     （先抓 keep[g]，写完再恢复，gfx:4082-4090）。section=='wz' 时只写 6/7 的两个槽。
--   * 装备皮肤 = customizationSetup.operatorCustomization[op].skin:set(lootIndex)，
--     组由 opGroups() 决定（wz→6,7；mp→3,4；没有分区→3,4,6,7），gfx:4093-4098。
--     皮肤必须写 lootIndex（写 ref 会破坏数值字段，上游注释 gfx:3951-3953）。
--   * 终结技 = operatorCustomization[op].execution:set(lootIndex)，gfx:4273-4277。
-- 只读引擎数据，只有玩家点「装备」才写；不镜像、不缓存回写（PITFALLS §5）。
-- ============================================================================
local PCO = {
  cur = nil,            -- 当前页状态（menu / deps / side / idx / left / mode / sidx / stop / fi / ftop）
  ticks = 0,
  log = {},             -- 最近 40 条操作记录（出问题时看这个，没有 G.log）
  navShown = false,     -- 手柄按下过才画焦点框（上游 G.navShown）
  -- 颜色：与 part_pchub 同一色系（老外 ACC/DARK/PNL/GRY/WHT → 本包 C_*）
  ACCENT = C_ON, DARK = C_TXT_ON, PANEL = C_PANEL, GREY = C_DIM,
  SUB = 0x404040, WHITE = 0xF2F2F2, SEL = 2631720,
  -- 布局：干员行 8 张卡（200x226）、皮肤列 6 行（老外 OV/OCW/OCH/SV，gfx:4102-4103/4178）
  OV = 8, OCW = 200, OCH = 226, SV = 6,
  -- FINISHERS 网格 7x3（老外 FC/FR/FW/FH，gfx:4260）
  FC = 7, FR = 3, FW = 246, FH = 180,
  -- 主菜单场景里的站位（老外 OPOSE，gfx:4104）
  POSE = 'mgl_fe_squad_lobby_wpn_plr01',
  -- 只读常量：列表 / 装备循环复用，不在每次 build / 每次写组时新建表
  TABLBL = { '对战', '武器', '干员', '兵营' },
  GROUPS = { wz = { 6, 7 }, mp = { 3, 4 }, all = { 3, 4, 6, 7 } },
}

-- ---------------------------------------------------------------- 基础 helper
-- PH 是 part_pchub.lua 的 chunk 级 local。本文件必须排在它后面；真排错了（PH 被解析成
-- 全局 nil）时这里返回 nil，页面报错退出而不是半画一棵树。
function PCO.ph()
  local ph = PH
  if type(ph) == 'table' and type(ph.rect) == 'function' then return ph end
  return nil
end

-- 这些原来是 pcall(function() ... end)：每次列表刷新查名字/皮肤/装备都会新建闭包。
-- 挂成 PCO 的固定函数后仍由 pcall 包着，抛错时的返回值与原写法一致。
function PCO._rawName(o) return LocalizeString(OPERATOR.GetName(o.ref)) end
function PCO._skins(o) return OPERATOR.GetSkinsTableForOperator(o) end
function PCO._eqOpRef(side) return OPERATOR.GetEquippedOperatorRef(0, side) end
function PCO._eqOpData(side) return PLAYER_DATA.IO(0, 3).customizationSetup.operators[side]:get() end
function PCO._eqSkinRef(o) return OPERATOR.GetEquippedItemForLootType(0, o.ref, 8) end
function PCO._eqExecRef(op) return OPERATOR.GetEquippedExecutionDetailsByOperatorRef(0, op.ref) end
function PCO._execs(op) return OPERATOR.GetExecutionsForOperator(op.ref, 0) end
function PCO._getParent(e) return e:getParent() end

-- 老外 I()（gfx:3960-3965）：材质名可能不存在（离线档案），失败就整块透明，不留白框。
function PCO.img(p, mat, x, y, w, h)
  local e = LUI.UIImage.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  local ok = type(mat) == 'string' and mat ~= ''
  if ok then
    -- RegisterMaterial 成功的句柄在同一页会话里不再变；PCO.open 会清空此表。
    local cache = PCO.matT
    local handle = cache and cache[mat]
    if handle == nil then
      local a, m = pcall(RegisterMaterial, mat)
      if not a then
        ok = false
      else
        if m then
          if not cache then cache = {} PCO.matT = cache end
          cache[mat] = m
        end
        ok = pcall(e.setImage, e, m)
      end
    else
      ok = pcall(e.setImage, e, handle)
    end
  end
  if not ok then pcall(e.SetAlpha, e, 0) end
  p:addElement(e)
  return e
end

-- 点击区：同时登记到本页的 nav 列表（焦点框用），再交给 PH.hit（它负责 pcall + 手柄钩子）。
function PCO.hit(p, id, x, y, w, h, fn)
  local st = PCO.cur
  if st and st.root == p then
    st.items = st.items or {}
    st.items[#st.items + 1] = { id = id, x = x, y = y, w = w, h = h, action = fn }
  end
  local ph = PCO.ph()
  if not ph then return nil end
  return ph.hit(p, id, x, y, w, h, fn)
end

-- 整页根是按钮：空白处的点击会被 LUI 交给根的第一个按钮（= PLAY 页签），页面会自己关掉
-- （上游 opSwallow 的注释，gfx:4132-4138）。根把这类点击吃掉。
function PCO.swallow(o)
  pcall(o.registerEventHandler, o, 'button_action', PCO._swallowEvent)
  pcall(o.registerEventHandler, o, 'button_action_disable', PCO._swallowEvent)
end

function PCO._swallowEvent() return true end

-- 手柄焦点框（老外 navRing，gfx:512-521）：四块 4px 黄条围住当前项。
function PCO.ring()
  local st = PCO.cur
  if not st or not st.root or not PCO.navShown then return end
  local ph = PCO.ph()
  if not ph then return end
  local it
  for _, x in ipairs(st.items or {}) do if x.id == st.focusId then it = x end end
  if not it then return end
  if st.ringEl then pcall(function() st.ringEl:RemoveFromParent() end) end
  local r = LUI.UIElement.new()
  r:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  local t = 4
  local x, y, w, h = it.x - t, it.y - t, it.w + 2 * t, it.h + 2 * t
  ph.rect(r, x, y, w, t, PCO.ACCENT, 1)
  ph.rect(r, x, y + h - t, w, t, PCO.ACCENT, 1)
  ph.rect(r, x, y, t, h, PCO.ACCENT, 1)
  ph.rect(r, x + w - t, y, t, h, PCO.ACCENT, 1)
  st.root:addElement(r)
  st.ringEl = r
end

-- ---------------------------------------------------------------- 文本工具
-- 老外 clean / L / U / K（gfx:3976 / 3993-3997 / 3998 / 4017）
function PCO.clean(v)
  v = tostring(v or '')
  if v:find('xhash', 1, true) or v:sub(1, 1) == '@' then return '' end
  return v
end

-- 只对 'a/b' 或 'a_b'（不含空格）这类本地化键调 LocalizeString；已经本地化的中文原样返回。
function PCO.L(s)
  s = PCO.clean(s)
  if s == '' then return '' end
  if s:find('/', 1, true) or (s:find('_', 1, true) and not s:find(' ', 1, true)) then
    local ok, v = pcall(LocalizeString, s)
    v = ok and PCO.clean(v) or ''
    if v ~= '' then s = v end
  end
  return s
end

function PCO.U(s) return string.upper(s or '') end

-- 只留字母数字（游戏文本里带不换行空格）
function PCO.K(s) return (string.upper(s or ''):gsub('[^%w]', '')) end

-- ---------------------------------------------------------------- 数据
-- 老外 opAll（gfx:4024-4027）：整张干员表只取一次；取不到就空表（上游同样每拍重试）。
function PCO.opAll()
  if not PCO.all then
    local O = rawget(_G, 'OPERATOR')
    if type(O) ~= 'table' or type(O.GetAllOperatorsDataTable) ~= 'function' then return {} end
    local ok, t = pcall(O.GetAllOperatorsDataTable, 0)
    if ok and type(t) == 'table' and #t > 0 then PCO.all = t end
  end
  return PCO.all or {}
end

-- 老外 opList/opList2（gfx:4032-4041）：side 0/1 = 两个阵营，2 = 战区（两阵营合一）
function PCO.opList(side)
  PCO.lists = PCO.lists or {}
  if side == 2 then
    if not PCO.lists[2] then
      local l = {}
      for s2 = 0, 1 do
        for _, x in ipairs(PCO.opList(s2)) do l[#l + 1] = x end
      end
      if #l > 0 then PCO.lists[2] = l end
      return l
    end
    return PCO.lists[2]
  end
  if not PCO.lists[side] then
    local l = {}
    for _, o in ipairs(PCO.opAll()) do
      if tonumber(o.superfaction) == side then l[#l + 1] = o end
    end
    if #l > 0 then PCO.lists[side] = l end
    return l
  end
  return PCO.lists[side]
end

function PCO.opSkins(o)
  PCO.skinT = PCO.skinT or {}
  local s = PCO.skinT[o.ref]
  if not s then
    local ok, v = pcall(PCO._skins, o)
    s = ok and type(v) == 'table' and v or {}
    PCO.skinT[o.ref] = s
  end
  return s
end

function PCO.opDefSkin(o)
  PCO.defSkinT = PCO.defSkinT or {}
  local hit = PCO.defSkinT[o.ref]
  if hit ~= nil then
    if hit == false then return nil end
    return hit
  end
  for _, x in ipairs(PCO.opSkins(o)) do
    if x.ref == o.defaultSkin then PCO.defSkinT[o.ref] = x return x end
  end
  PCO.defSkinT[o.ref] = false
end

function PCO.opNames0(o)
  local ok, v = pcall(PCO._rawName, o)
  return PCO.U(ok and PCO.clean(v) or '')
end

-- 老外 opName（gfx:4050-4059）：名字 → codeName → ref；jup_mp_india 的名字是占位
-- 'BLUEPRINT' 且头像加载不出来，用默认皮肤（Potshot）的名字/图代替。
function PCO.opName(o)
  PCO.names = PCO.names or {}
  local n = PCO.names[o.ref]
  if not n then
    local ok, v = pcall(PCO._rawName, o)
    n = ok and PCO.clean(v) or ''
    if n == '' then n = PCO.L(o.codeName) end
    if n == '' then n = tostring(o.ref) end
    n = PCO.U(n)
    if PCO.K(n) == 'BLUEPRINT' then
      local d = PCO.opDefSkin(o)
      if d then
        local dn = PCO.U(PCO.L(d.name))
        if dn ~= '' then n = dn end
      end
    end
    PCO.names[o.ref] = n
  end
  return n
end

function PCO.cardImg(o)
  -- 卡面只由干员静态数据决定：缓存后每次 build 不再重跑 LocalizeString + pcall。
  PCO.cardT = PCO.cardT or {}
  local img = PCO.cardT[o.ref]
  if img ~= nil then return img end
  local nm = PCO.opNames0(o)
  if nm == '' then return o.iconLarge end   -- 名字还未取到：不缓存，下次重试
  img = o.iconLarge
  if PCO.K(nm) == 'BLUEPRINT' then
    local d = PCO.opDefSkin(o)
    if d and d.lootImageLg then img = d.lootImageLg end
  end
  if img ~= nil then PCO.cardT[o.ref] = img end
  return img
end

function PCO.skinName(s)
  PCO.skinN = PCO.skinN or {}
  local k = tostring(s.ref)
  local n = PCO.skinN[k]
  if not n then
    n = PCO.U(PCO.L(s.name))
    if n == '' then n = PCO.U(tostring(s.ref)) end
    PCO.skinN[k] = n
  end
  return n
end

-- ---------------------------------------------------------------- 读玩家数据
function PCO.section(st)
  st = st or PCO.cur
  local d = st and st.deps or nil
  if type(d) == 'table' and type(d.section) == 'function' then
    local ok, v = pcall(d.section)
    if ok then return v end
  end
  return nil
end

function PCO.wzSide(st) return PCO.section(st) == 'wz' end

function PCO.sideVal(st)
  local d = st and st.deps or nil
  if type(d) == 'table' and type(d.side) == 'function' then
    local ok, v = pcall(d.side)
    if ok and tonumber(v) ~= nil then return tonumber(v) == 1 and 1 or 0 end
  end
  return 0
end

function PCO.opGroups(st)
  local sc = PCO.section(st)
  if sc == 'wz' then return PCO.GROUPS.wz end
  if sc == 'mp' then return PCO.GROUPS.mp end
  return PCO.GROUPS.all   -- 没有分区页：四个组全写（上游默认，gfx:4031）
end

-- 老外 eqOp（gfx:4065-4071）：先问引擎，空则读 PLAYER_DATA 的 customizationSetup
function PCO.eqOp(side)
  if side == 2 then side = PCO.sideVal(PCO.cur) end
  local r
  local ok, v = pcall(PCO._eqOpRef, side)
  if ok then r = v end
  if type(r) ~= 'string' or r == '' then
    local ok2, v2 = pcall(PCO._eqOpData, side)
    if ok2 then r = v2 end
  end
  return r
end

function PCO.eqSkin(o)
  local ok, r = pcall(PCO._eqSkinRef, o)
  if ok then return r end
end

-- ---------------------------------------------------------------- 装备（唯一的写入点）
-- 老外 equipOp（gfx:4073-4092）逐行照搬：
--   * 战区：只写 6/7 组的两个阵营槽（多人 3/4 组保持 SpecGru/KorTac 各自的干员）
--   * 多人：先记下 6/7（战区）的原值，写 3/4/6/7 的当前阵营槽，再把另一阵营槽按 keep 还原，
--     最后把 6/7 恢复成原来的战区值
function PCO.equipOp(o)
  local st = PCO.cur
  if not o then return false end
  if PCO.wzSide(st) then
    local n = 0
    for _, g in ipairs(PCO.GROUPS.wz) do
      if pcall(function()
        local c = PLAYER_DATA.IO(0, g).customizationSetup
        for s2 = 0, 1 do
          if c.operators[s2]:get() ~= o.ref then c.operators[s2]:set(o.ref) end
        end
      end) then n = n + 1 end
    end
    PCO.logAdd('equipped ' .. tostring(o.ref) .. ' (warzone, ' .. n .. ' groups)')
    return true
  end
  local other = {}
  if PCO.section(st) == 'mp' then
    for _, g in ipairs(PCO.GROUPS.wz) do
      pcall(function()
        local c = PLAYER_DATA.IO(0, g).customizationSetup
        other[g] = { c.operators[0]:get(), c.operators[1]:get() }
      end)
    end
  end
  local side = tonumber(o.superfaction) or 0
  local keep = {}
  for _, g in ipairs(PCO.GROUPS.all) do
    pcall(function() keep[g] = PLAYER_DATA.IO(0, g).customizationSetup.operators[1 - side]:get() end)
  end
  local ok, err = pcall(OPERATOR.SetEquippedOperatorRef, 0, side, o.ref)
  for _, g in ipairs(PCO.GROUPS.all) do
    pcall(function()
      local c = PLAYER_DATA.IO(0, g).customizationSetup
      local cur = c.operators[side]
      if cur:get() ~= o.ref then cur:set(o.ref) end
      local k, m = keep[g], c.operators[1 - side]
      if type(k) == 'string' and k ~= '' and m:get() ~= k then m:set(k) end
    end)
  end
  for g, v in pairs(other) do
    pcall(function()
      local c = PLAYER_DATA.IO(0, g).customizationSetup
      for s2 = 0, 1 do
        if type(v[s2 + 1]) == 'string' and v[s2 + 1] ~= '' and c.operators[s2]:get() ~= v[s2 + 1] then
          c.operators[s2]:set(v[s2 + 1])
        end
      end
    end)
  end
  PCO.logAdd('equipped ' .. tostring(o.ref) .. ' (' .. (side == 0 and 'SPECGRU' or 'KORTAC') .. ')'
    .. (ok and '' or (' error ' .. tostring(err))))
  return ok
end

-- 老外 equipSkin（gfx:4093-4098）：皮肤必须先让这个干员在位（否则写的是别人的槽）
function PCO.equipSkin(o, s)
  if not o or not s then return false end
  local st = PCO.cur
  local want = PCO.wzSide(st) and 2 or (tonumber(o.superfaction) or 0)
  if PCO.eqOp(want) ~= o.ref then PCO.equipOp(o) end
  local n = 0
  for _, g in ipairs(PCO.opGroups(st)) do
    if pcall(function()
      PLAYER_DATA.IO(0, g).customizationSetup.operatorCustomization[o.ref].skin:set(tonumber(s.lootIndex) or s.lootIndex)
    end) then n = n + 1 end
  end
  PCO.logAdd(tostring(o.ref) .. ' skin ' .. tostring(s.ref) .. ' (' .. tostring(s.lootIndex) .. ', ' .. n .. ' groups)')
  return n > 0
end

-- ---------------------------------------------------------------- FINISHERS 数据
function PCO.opExecs(op)
  PCO.execT = PCO.execT or {}
  local l = PCO.execT[op.ref]
  -- 没有 UI 数据的终结技（icon_execution_base 且不是 execution_001）上游直接丢掉：
  -- 它们会显示成一排白图（gfx:4264-4269）。
  if not l then
    local ok, v = pcall(PCO._execs, op)
    l = {}
    for _, e in ipairs(ok and type(v) == 'table' and v or {}) do
      if not (type(e) == 'table' and e.icon == 'icon_execution_base' and e.ref ~= 'execution_001') then
        l[#l + 1] = e
      end
    end
    if #l > 0 then PCO.execT[op.ref] = l end
  end
  return l
end

function PCO.execName(e)
  PCO.execN = PCO.execN or {}
  local k = tostring(e.ref)
  local n = PCO.execN[k]
  if not n then
    n = PCO.U(PCO.L(e.name))
    if n == '' then n = PCO.U(tostring(e.ref)) end
    PCO.execN[k] = n
  end
  return n
end

function PCO.eqExec(op)
  local ok, r = pcall(PCO._eqExecRef, op)
  return ok and type(r) == 'table' and r.ref or nil
end

function PCO.equipExec(op, e)
  if not op or not e then return false end
  local v = tonumber(e.lootIndex) or e.lootIndex
  local n = 0
  for _, g in ipairs(PCO.opGroups(PCO.cur)) do
    if pcall(function()
      PLAYER_DATA.IO(0, g).customizationSetup.operatorCustomization[op.ref].execution:set(v)
    end) then n = n + 1 end
  end
  PCO.logAdd(tostring(op.ref) .. ' finisher ' .. tostring(e.ref) .. ' (' .. tostring(v) .. ', ' .. n .. ' groups)')
  return n > 0
end

-- 装备后展示值没变就不整页重建；旧路径的 build 本来也会先读同一个 eq/eqSkin/eqExec。
-- 展示值的快照由 build / finBuild 写入 st，装备本身每次仍照常调用（不丢写入行为）。
function PCO.equipOpRefresh(op)
  local st = PCO.cur
  if not st then return end
  PCO.equipOp(op)
  if PCO.eqOp(st.side) ~= st.eqOperator then PCO.build() end
end

function PCO.equipSkinRefresh(op, s)
  local st = PCO.cur
  if not st then return end
  PCO.equipSkin(op, s)
  if PCO.eqOp(st.side) ~= st.eqOperator or PCO.eqSkin(op) ~= st.eqSkinRef then PCO.build() end
end

function PCO.equipExecRefresh(op, e)
  local st = PCO.cur
  if not st then return end
  PCO.equipExec(op, e)
  if PCO.eqExec(op) ~= st.eqExecRef then PCO.build() end
end

-- ---------------------------------------------------------------- 3D 预览
-- 老外 opShow（gfx:4105-4110）：把干员的模型挂到主菜单场景的 0 号角色上。
-- 不传 head/body 时用引擎当前的（= 已装备的），拆页时用它还原。
function PCO.show(menu, head, body)
  local O = rawget(_G, 'OPERATOR')
  if type(O) ~= 'table' or not menu then return false end
  local ok, m = pcall(O.GetLocalPlayerCharacterModels, 0, 0)
  if not ok or type(m) ~= 'table' then return false end
  if head and body then m.headModel = head; m.bodyModel = body end
  return (pcall(O.ShowPlayerCharacters, menu, 0, { { characterModels = m, pose = PCO.POSE, index = 0 } }))
end

-- 老外 opPreview（gfx:4113-4118）：快速划过时每一帧都换模型会卡，改成停 8 拍后再换。
function PCO.preview(op, sk)
  local st = PCO.cur
  if not op or not sk or not sk.bodyModel or not st or not st.menu then return end
  local key = tostring(op.ref) .. '|' .. tostring(sk.ref)
  if PCO.prevKey == key then PCO.prevWant = nil return end
  if not PCO.prevWant or PCO.prevWant.key ~= key then
    PCO.prevWant = { key = key, head = sk.headModel, body = sk.bodyModel, n = 0 }
  end
end

-- ---------------------------------------------------------------- 页面生命周期
function PCO.logAdd(s)
  s = tostring(s)
  PCO.log[#PCO.log + 1] = s
  if #PCO.log > 40 then table.remove(PCO.log, 1) end
  -- 设备上看不到我们的表：留一份在 _G（ProjectWZMPageError 是同类做法）。
  rawset(_G, 'ProjectWZMPcOpsLog', table.concat(PCO.log, '\n'))
  local L = rawget(_G, 'Lab')
  if type(L) == 'table' and type(L.log) == 'function' then pcall(L.log, 'pcops', s) end
end

-- 菜单还在 FlowManager 的栈上（老外 stackHas，gfx:4018）：离开大厅 = 关页。
function PCO._stackHas(menu)
  local fm = LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
  if type(fm) ~= 'table' then return false end
  local ms = fm.menuInfoStack
  if not ms then return false end
  for _, m in ipairs(ms) do
    if m.menu == menu then return true end
  end
  return false
end

function PCO.onStack(menu)
  if not menu then return false end
  local ok, r = pcall(PCO._stackHas, menu)
  return ok and r == true
end

-- 控件还挂在树上？读不到父节点时按「活着」处理：绝不对可能已释放的元素调原生方法。
function PCO.alive(e)
  if not e then return false end
  local ok, par = pcall(PCO._getParent, e)
  if not ok then return true end
  return par ~= nil
end

-- 主菜单自己的 Please Wait 标签会盖在干员页上（老外 gfx:5070-5071 + 4129）。
-- 只钉我们自己钉的那个：大厅的 PH.hubHide 已经用 'pchub' 钉过时不要叠加，
-- 否则拆页时会把大厅的钉子一起拔掉。
function PCO.pinWait(menu)
  local pw = menu and menu.PleaseWait
  local ph = PCO.ph()
  if not pw or not ph then return end
  if pw._pchubPin then return end
  if PCO.waitA == nil then
    local ok, a = pcall(pw.GetAlpha, pw)
    if ok and a and a ~= 0 then PCO.waitA = a end
  end
  ph.hideKeep(pw, 'pcops')
end

function PCO.unpinWait(menu)
  local pw = menu and menu.PleaseWait
  local ph = PCO.ph()
  if pw and ph and pw._pchubPin == 'pcops' then ph.unpin(pw, PCO.waitA or 1) end
  PCO.waitA = nil
end

function PCO.close(menu)
  local st = PCO.cur
  PCO.cur = nil
  local hadPrev = PCO.prevKey          -- 下面要清引用，还原模型前先把 key 留住
  PCO.prevWant, PCO.prevKey = nil, nil
  if not st then return false end
  -- 传进来的菜单不是我们这张 = 旧菜单已经被引擎销毁：只丢引用，绝不碰旧控件
  if menu ~= nil and st.menu ~= menu then return false end
  local o = st.root
  st.root = nil
  -- 先把模型还原成「已装备的那个」（老外 4128）；菜单已经离开栈时不做（对象可能已释放）
  if hadPrev and st.menu and PCO.onStack(st.menu) then pcall(PCO.show, st.menu) end
  if o then pcall(function() o:RemoveFromParent() end) end
  -- 还原大厅根：PC hub 的视觉是我们盖住的（老外 G.pcRoot.SetAlpha 1）
  if st.hubRoot and PCO.alive(st.hubRoot) then pcall(st.hubRoot.SetAlpha, st.hubRoot, 1) end
  PCO.unpinWait(st.menu)
  if st.menu then pcall(function() st.menu.__labPcOps = nil end) end
  return true
end

-- 丢掉引用，不碰任何控件（树/菜单已经被引擎拆掉时用）。
function PCO.drop(menu)
  local st = PCO.cur
  PCO.cur = nil
  PCO.prevWant, PCO.prevKey = nil, nil
  PCO.waitA = nil
  if st and st.menu and (menu == nil or st.menu == menu) then
    pcall(function() st.menu.__labPcOps = nil end)
  end
  return false
end

-- 页内动作转发：优先函数形态，其次原生控件形态，都没有就明确记录（不静默 no-op）。
function PCO.fire(d, fn, widget)
  if type(d) ~= 'table' then return false end
  if type(d[fn]) == 'function' then
    local ok, err = pcall(d[fn])
    if not ok then PCO.logAdd('call ' .. fn .. ' failed: ' .. tostring(err)) end
    return ok
  end
  local w = widget and d[widget]
  if w then
    if type(d.press) == 'function' then
      pcall(d.press, w)
    else
      pcall(function() w:processEvent({ name = 'button_action', controller = 0, target = w }) end)
    end
    return true
  end
  rawset(_G, 'ProjectWZMPageError', 'pcops:unwired:' .. tostring(fn))
  PCO.logAdd('unwired: ' .. tostring(fn))
  return false
end

-- 顶栏（老外 tabBar，gfx:4002-4015）：本页在 OPERATORS（3）；其它页签跳出去前先拆本页。
function PCO.tabBar(o, cur, st)
  local ph = PCO.ph()
  if not ph then return end
  ph.rect(o, -1200, -540, 2400, 86, PCO.DARK, 0.95)
  ph.rect(o, -1200, -456, 2400, 4, PCO.ACCENT, 1)
  ph.text(o, ph.android(st) and 'WZM' or 'WZM  PC', -930, -515, 420, 36, 30, PCO.ACCENT)
  local tabs = PCO.TABLBL
  local tw = 18 * (#tabs - 1)
  for i = 1, #tabs do tw = tw + ph.TABW[i] end
  local x = -math.floor(tw / 2)
  for i, t in ipairs(tabs) do
    local w = ph.TABW[i]
    ph.text(o, t, x, -514, w, 34, 28, (i == cur) and PCO.WHITE or PCO.GREY, LUI.Alignment.Center)
    if i == cur then
      ph.rect(o, x + 10, -462, w - 20, 5, PCO.ACCENT, 1)
    else
      local n = i
      PCO.hit(o, 'WZMPcTab' .. i, x, -536, w, 80, function() PCO.tabGo(n) end)
    end
    x = x + w + 18
  end
  ph.text(o, string.upper(ph.name(st)), 530, -514, 400, 34, 26, PCO.WHITE, LUI.Alignment.Left)
end

-- 主标签页：本页是 3；左=2 武器、右=4 兵营，其它（含 1 对战）就是回大厅。
-- 老外 G.pcGoTab（gfx:5000-5005）：先拆页，再走大厅已导出的同一套动作。
function PCO.tabGo(n)
  local st = PCO.cur
  if not st then return false end
  if n == 3 then return false end
  local d = st.deps
  local menu = st.menu
  PCO.close(menu)
  if n == 1 then return true end
  if n == 2 then return PCO.fire(d, 'openGear', 'gear') end
  if n == 4 then return PCO.fire(d, 'openBarracks', 'barracks') end
  return false
end

-- 入口：老外 G.opOpen（gfx:4244-4255）
function PCO.open(menu, deps)
  if not menu then return nil end
  local O = rawget(_G, 'OPERATOR')
  if type(O) ~= 'table' then
    rawset(_G, 'ProjectWZMPageError', 'pcops:no-operator-api')
    PCO.logAdd('open failed: OPERATOR API missing')
    return nil end
  if not PCO.ph() then
    rawset(_G, 'ProjectWZMPageError', 'pcops:no-ph')
    return nil end
  deps = type(deps) == 'table' and deps or {}
  -- 同一菜单上重开：先拆旧树（老外 opBuild 开头），但不还原大厅 alpha（马上还要盖住）
  local old = PCO.cur
  if old and old.root then pcall(function() old.root:RemoveFromParent() end) end
  local st = {
    menu = menu, deps = deps,
    side = 0, idx = 1, left = 0, mode = 'grid', sidx = nil, stop = 1,
    items = {},
  }
  PCO.cur = st
  PCO.navShown = false
  PCO.prevKey, PCO.prevWant = nil, nil
  PCO.matT = {}                         -- 新一页会话：材质句柄缓存按页失效
  st.side = PCO.wzSide(st) and 2 or PCO.sideVal(st)
  -- 打开时选到「当前已装备的那个」（老外 4251-4252）
  local eq = PCO.eqOp(st.side)
  for i, o in ipairs(PCO.opList(st.side)) do
    if o.ref == eq then st.idx = i end
  end
  if not PCO.build() then
    PCO.cur = nil
    rawset(_G, 'ProjectWZMPageError', 'pcops:build-failed')
    return nil
  end
  PCO.logAdd('operators page (' .. #PCO.opList(0) .. ' + ' .. #PCO.opList(1) .. ' operators)')
  return true
end

-- 侧=阵营切换（touch 与手柄共用）：老外 4157
function PCO.pickSide(s)
  local st = PCO.cur
  if not st then return end
  s = (tonumber(s) == 1) and 1 or 0
  if st.side == s then return end
  st.side, st.idx, st.left, st.mode, st.sidx, st.stop = s, 1, 0, 'grid', nil, 1
  PCO.build()
end

-- 皮肤列翻页（触摸用；上游用拖动 G.tsAdd，我们不做全局触摸钩子）
function PCO.skinPage(d)
  local st = PCO.cur
  if not st then return end
  local op = PCO.opList(st.side)[st.idx]
  if not op then return end
  local n = #PCO.opSkins(op)
  if n <= 0 then return end
  local hi = math.max(1, n - PCO.SV + 1)
  local stop = math.max(1, math.min(hi, (st.stop or 1) + d))
  if stop == st.stop then return end
  st.stop = stop
  if st.sidx then st.sidx = math.max(1, math.min(n, stop)) end
  PCO.build()
end

-- 干员行左右翻（老外 4228-4229）：逐张移动，不改当前选中项以外的状态
function PCO.rowMove(d)
  local st = PCO.cur
  if not st then return end
  local n = #PCO.opList(st.side)
  if d < 0 then
    if st.left <= 0 then return end
    st.left = st.left - 1
    if st.idx > st.left + PCO.OV then st.idx = st.left + PCO.OV end
  else
    if st.left >= n - PCO.OV then return end
    st.left = st.left + 1
    if st.idx <= st.left then st.idx = st.left + 1 end
  end
  st.sidx = nil
  PCO.build()
end

-- ---------------------------------------------------------------- 构建整页
function PCO.build()
  local st = PCO.cur
  if not st then return nil end
  local ph = PCO.ph()
  if not ph then return nil end
  local menu = st.menu
  local old = st.root
  st.root = nil
  st.ringEl = nil
  st.items = {}
  if old then pcall(function() old:RemoveFromParent() end) end
  local list = PCO.opList(st.side)
  local n = #list
  st.idx = math.max(1, math.min(st.idx or 1, math.max(n, 1)))
  if st.mode == 'fin' and list[st.idx] then return PCO.finBuild(menu, list[st.idx]) end
  local o = LUI.UIButton.new()
  o.id = 'WZMOperators'
  o:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  PCO.swallow(o)
  st.root = o
  PCO.tabBar(o, 3, st)
  -- 左上：阵营页签 / 战区标题（老外 4150-4158）
  ph.rect(o, -960, -452, 620, 90, 0, 0.45)
  if st.side == 2 then
    ph.text(o, 'WARZONE OPERATORS', -930, -420, 600, 34, 26, PCO.WHITE)
    ph.rect(o, -930, -382, 170, 5, PCO.ACCENT, 1)
  else
    for i = 1, 2 do
      local s = i - 1
      local sel = (s == st.side)
      local x = -930 + (i - 1) * 260
      ph.text(o, ph.SIDES[s], x, -420, 240, 34, 26, sel and PCO.WHITE or PCO.GREY)
      if sel then ph.rect(o, x, -382, 170, 5, PCO.ACCENT, 1) end
      PCO.hit(o, 'WZMOpTab' .. i, x, -430, 240, 60, function() PCO.pickSide(s) end)
    end
  end
  local eq = PCO.eqOp(st.side)
  st.eqOperator = eq
  local op = list[st.idx]
  local sk = op and PCO.opSkins(op) or {}
  local cur = op and PCO.eqSkin(op)
  st.eqSkinRef = cur
  -- 中左：当前干员的名字 / 阵营 / 已装备标记 / 终结技入口（老外 4162-4172）
  if op then
    ph.rect(o, -960, 58, 700, 146, 0, 0.6)
    ph.text(o, PCO.opName(op), -930, 70, 660, 64, 58, PCO.WHITE)
    ph.text(o, PCO.U(PCO.L(op.factionRef)), -930, 140, 400, 28, 22, PCO.GREY)
    if op.ref == eq then ph.text(o, '已 装 备', -930, 172, 300, 26, 20, PCO.ACCENT) end
    ph.rect(o, -500, 140, 220, 52, PCO.PANEL, 0.95)
    ph.rect(o, -500, 140, 6, 52, PCO.ACCENT, 1)
    ph.text(o, '终 结 技', -484, 152, 150, 28, 24, PCO.WHITE)
    ph.text(o, 'Y', -330, 154, 40, 26, 22, PCO.ACCENT, LUI.Alignment.Center)
    PCO.hit(o, 'WZMOpFinBtn', -500, 140, 220, 52, function() PCO.finOpen() end)
  end
  -- 右侧：皮肤列（老外 4173-4200）
  if op then
    if not st.sidx then
      st.sidx = 1
      for j, s in ipairs(sk) do if s.ref == cur then st.sidx = j end end
    end
    st.sidx = math.max(1, math.min(st.sidx, math.max(#sk, 1)))
    local SV = PCO.SV
    local stop = st.stop or 1
    if st.sidx < stop then stop = st.sidx
    elseif st.sidx > stop + SV - 1 then stop = st.sidx - SV + 1 end
    stop = math.max(1, math.min(stop, math.max(1, #sk - SV + 1)))
    st.stop = stop
    ph.rect(o, 560, -430, 380, 600, 0, 0.55)
    ph.text(o, '皮 肤', 580, -420, 200, 30, 24, (st.mode == 'skin') and PCO.WHITE or PCO.GREY)
    ph.text(o, #sk > 0 and (st.sidx .. ' / ' .. #sk) or '', 760, -418, 120, 28, 20, PCO.GREY)
    -- 触摸翻页：手柄是 U/D，触摸用户没有方向键，给两个小按钮（等价于窗口上/下移一行）
    if #sk > SV then
      ph.text(o, '^', 880, -424, 26, 26, 20, PCO.GREY, LUI.Alignment.Center)
      PCO.hit(o, 'WZMOpSkinUp', 876, -428, 34, 32, function() PCO.skinPage(-1) end)
      ph.text(o, 'v', 908, -424, 26, 26, 20, PCO.GREY, LUI.Alignment.Center)
      PCO.hit(o, 'WZMOpSkinDown', 904, -428, 34, 32, function() PCO.skinPage(1) end)
    end
    for k = 1, SV do
      local j = stop + k - 1
      local s = sk[j]
      if s then
        local y = -380 + (k - 1) * 90
        local isEq = (s.ref == cur)
        local foc = (st.mode == 'skin' and j == st.sidx)
        ph.rect(o, 575, y, 350, 82, foc and PCO.SEL or PCO.PANEL, 0.95)
        ph.rect(o, 575, y, 6, 82, PCO.ACCENT, (isEq or foc) and 1 or 0)
        PCO.img(o, s.lootImageLg, 589, y + 5, 72, 72)
        ph.text(o, PCO.skinName(s), 672, y + 14, 245, 28, 20, (s.isUnlocked == false) and PCO.GREY or PCO.WHITE)
        ph.text(o, isEq and '已装备' or ((s.isUnlocked == false) and '已锁定' or ''),
          672, y + 46, 245, 22, 16, isEq and PCO.ACCENT or PCO.GREY)
        local jj = j
        PCO.hit(o, 'WZMOpSkin' .. k, 575, y, 350, 82, function()
          if st.mode == 'skin' and st.sidx == jj then
            PCO.equipSkinRefresh(op, sk[jj])
          else
            st.mode = 'skin'; st.sidx = jj
            PCO.build()
          end
        end)
      end
    end
    if #sk == 0 then ph.text(o, '无 可 用 皮 肤', 580, -370, 340, 28, 22, PCO.GREY) end
  end
  -- 底部：干员行（老外 4201-4230）
  st.left = st.left or 0
  if st.idx - 1 < st.left then st.left = st.idx - 1
  elseif st.idx > st.left + PCO.OV then st.left = st.idx - PCO.OV end
  st.left = math.max(0, math.min(st.left, math.max(0, n - PCO.OV)))
  local OCW, OCH, OV = PCO.OCW, PCO.OCH, PCO.OV
  local rx = -OV * (OCW + 12) / 2 + 6
  local ry = 232
  ph.rect(o, -1200, ry - 16, 2400, OCH + 40, 0, 0.55)
  for k = 1, OV do
    local i = st.left + k
    local p = list[i]
    if p then
      local x = rx + (k - 1) * (OCW + 12)
      local isEq = (p.ref == eq)
      local foc = (i == st.idx)
      ph.rect(o, x - 3, ry - 3, OCW + 6, OCH + 6,
        foc and PCO.WHITE or (isEq and PCO.ACCENT or PCO.SEL), 1)
      ph.rect(o, x, ry, OCW, OCH, PCO.PANEL, 1)
      PCO.img(o, PCO.cardImg(p), x, ry, OCW, OCH - 40)
      ph.rect(o, x, ry + OCH - 40, OCW, 40, 0, 0.8)
      ph.text(o, PCO.opName(p), x + 4, ry + OCH - 34, OCW - 8, 26, 20, PCO.WHITE)
      if isEq then
        ph.rect(o, x, ry, OCW, 24, PCO.ACCENT, 1)
        ph.text(o, '已装备', x, ry + 3, OCW, 20, 16, PCO.DARK, LUI.Alignment.Center)
      end
      local ii = i
      PCO.hit(o, 'WZMOpCell' .. k, x, ry, OCW, OCH, function()
        if st.mode == 'grid' and st.idx == ii then
          PCO.equipOpRefresh(list[ii])
        else
          st.idx = ii; st.mode = 'grid'; st.sidx = nil; st.stop = 1
          PCO.build()
        end
      end)
    end
  end
  -- 行两端的箭头：到头时压暗（老外 4227-4229：压暗也留点击区，快速连点不会穿到下面）
  PCO.hit(o, 'WZMOpLeft', -960, ry, 60, OCH, function() PCO.rowMove(-1) end)
  ph.text(o, '<', -960, ry + OCH / 2 - 24, 60, 48, 44, st.left > 0 and PCO.WHITE or 4210752, LUI.Alignment.Center)
  PCO.hit(o, 'WZMOpRight', 900, ry, 60, OCH, function() PCO.rowMove(1) end)
  ph.text(o, '>', 900, ry + OCH / 2 - 24, 60, 48, 44, st.left < n - OV and PCO.WHITE or 4210752, LUI.Alignment.Center)
  ph.text(o, n > 0 and (st.idx .. ' / ' .. n) or '无 干 员', -200, ry - 46, 400, 26, 20, PCO.GREY, LUI.Alignment.Center)
  -- 底部操作提示（老外 4231-4232）
  ph.rect(o, -1200, 488, 2400, 52, PCO.DARK, 0.85)
  local hint
  if st.mode == 'skin' then
    hint = 'A 装备皮肤        上/下 皮肤        Y 终结技        B 干员'
  elseif st.side == 2 then
    hint = 'A 装备        左/右 干员        上 皮肤        Y 终结技        LB/RB 页签        B 返回'
  else
    hint = 'A 装备        左/右 干员        上 皮肤        Y 终结技        LT/RT 阵营        LB/RB 页签        B 返回'
  end
  ph.text(o, hint, -660, 500, 1600, 28, 22, 14540253)
  PCO.hit(o, 'WZMBack', -930, 470, 240, 60, function() PCO.event('B') end)
  ph.text(o, 'BACK', -930, 482, 240, 34, 26, PCO.WHITE, LUI.Alignment.Center)
  -- 焦点 id：老外 4233 —— 焦点框跟着页面自己的选择走
  if st.mode == 'skin' and op then
    st.focusId = 'WZMOpSkin' .. (st.sidx - (st.stop or 1) + 1)
  elseif st.idx - st.left >= 1 and st.idx - st.left <= OV then
    st.focusId = 'WZMOpCell' .. (st.idx - st.left)
  end
  menu:addElement(o)
  st.menu.__labPcOps = o
  -- 盖住大厅：干员站在场景中间，hub 的背景/卡片必须让位（老外 4236）
  local hub = (ph.cur and ph.cur.root) or nil
  if hub and ph.cur.menu == menu then
    st.hubRoot = hub
    pcall(hub.SetAlpha, hub, 0)
  end
  PCO.pinWait(menu)
  PCO.ring()
  -- 3D 预览：当前皮肤，否则已装备的，再否则第一个（老外 4238-4242）
  if op then
    local s = (st.mode == 'skin') and sk[st.sidx] or nil
    if not s then
      for _, x in ipairs(sk) do if x.ref == cur then s = x end end
    end
    PCO.preview(op, s or sk[1])
  end
  return o
end

-- ---------------------------------------------------------------- FINISHERS 子页
-- 老外 G.opFinOpen（4278-4284）：从干员页进，聚焦当前已装备的终结技
function PCO.finOpen()
  local st = PCO.cur
  if not st then return end
  local op = PCO.opList(st.side)[st.idx]
  if not op then return end
  local l = PCO.opExecs(op)
  local eq = PCO.eqExec(op)
  st.mode, st.fi, st.ftop = 'fin', 1, 0
  for i, e in ipairs(l) do if e.ref == eq then st.fi = i end end
  PCO.build()
end

-- 老外 opFinBuild（4285-4340）：网格 7x3，A 装备，B 回干员页
function PCO.finBuild(menu, op)
  local st = PCO.cur
  if not st then return nil end
  local ph = PCO.ph()
  if not ph then return nil end
  local FC, FR, FW, FH = PCO.FC, PCO.FR, PCO.FW, PCO.FH
  local l = PCO.opExecs(op)
  local n = #l
  local eq = PCO.eqExec(op)
  st.eqExecRef = eq
  st.fi = math.max(1, math.min(st.fi or 1, math.max(n, 1)))
  local row = math.floor((st.fi - 1) / FC)
  st.ftop = st.ftop or 0
  if row < st.ftop then st.ftop = row
  elseif row > st.ftop + FR - 1 then st.ftop = row - FR + 1 end
  local o = LUI.UIButton.new()
  o.id = 'WZMOperators'
  o:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  PCO.swallow(o)
  st.root = o
  PCO.tabBar(o, 3, st)
  -- 子页签：干员 / 终结技（老外 4296-4303）
  ph.rect(o, -960, -452, 620, 90, 0, 0.45)
  local subs = { '干 员', '终 结 技' }
  for i, t in ipairs(subs) do
    local sel = (i == 2)
    local x = -930 + (i - 1) * 260
    ph.text(o, t, x, -420, 240, 34, 26, sel and PCO.WHITE or PCO.GREY)
    if sel then
      ph.rect(o, x, -382, 190, 5, PCO.ACCENT, 1)
    else
      PCO.hit(o, 'WZMOpFinTab' .. i, x, -430, 240, 60, function()
        st.mode = 'grid'; st.sidx = nil; PCO.build()
      end)
    end
  end
  local e = l[st.fi]
  ph.rect(o, -960, -350, 1250, 130, 0, 0.6)
  ph.text(o, PCO.opName(op), -930, -340, 800, 30, 24, PCO.GREY)
  ph.text(o, e and PCO.execName(e) or '无 终 结 技', -930, -306, 1100, 60, 54, PCO.WHITE)
  if e then
    ph.text(o, e.ref == eq and '已装备' or 'A  装备', -930, -246, 400, 24, 20,
      e.ref == eq and PCO.ACCENT or PCO.GREY)
  end
  ph.text(o, n > 0 and (st.fi .. ' / ' .. n) or '', 700, -250, 230, 26, 22, PCO.GREY, LUI.Alignment.Center)
  if e then PCO.img(o, e.lootImage or e.image, 600, -440, 330, 186) end
  local gx = -math.floor((FC * (FW + 12) - 12) / 2)
  local gy = -200
  ph.rect(o, -1200, gy - 14, 2400, FR * (FH + 12) + 16, 0, 0.55)
  for r = 0, FR - 1 do
    for c = 0, FC - 1 do
      local i = (st.ftop + r) * FC + c + 1
      local x = l[i]
      if x then
        local px0 = gx + c * (FW + 12)
        local py = gy + r * (FH + 12)
        local isEq = (x.ref == eq)
        local foc = (i == st.fi)
        ph.rect(o, px0 - 3, py - 3, FW + 6, FH + 6,
          foc and PCO.WHITE or (isEq and PCO.ACCENT or PCO.SEL), 1)
        ph.rect(o, px0, py, FW, FH, PCO.PANEL, 1)
        PCO.img(o, x.lootImage or x.image, px0 + 8, py + 4, FW - 16, FH - 44)
        ph.rect(o, px0, py + FH - 38, FW, 38, 0, 0.8)
        ph.text(o, PCO.execName(x), px0 + 4, py + FH - 32, FW - 8, 24, 18,
          (x.isUnlocked == false) and PCO.GREY or PCO.WHITE)
        if isEq then
          ph.rect(o, px0, py, FW, 24, PCO.ACCENT, 1)
          ph.text(o, '已装备', px0, py + 3, FW, 20, 16, PCO.DARK, LUI.Alignment.Center)
        end
        local ii = i
        PCO.hit(o, 'WZMOpFin' .. (r * FC + c + 1), px0, py, FW, FH, function()
          if st.fi == ii then
            PCO.equipExecRefresh(op, l[ii])
          else
            st.fi = ii
            PCO.build()
          end
        end)
      end
    end
  end
  -- 网格上下翻页（老外 4330-4331）
  if st.ftop > 0 then
    PCO.hit(o, 'WZMOpFinUp', 880, gy - 14, 80, 60, function()
      st.ftop = st.ftop - 1; st.fi = math.max(1, st.fi - FC); PCO.build()
    end)
    ph.text(o, '^', 880, gy - 10, 80, 48, 40, PCO.WHITE, LUI.Alignment.Center)
  end
  if (st.ftop + FR) * FC < n then
    PCO.hit(o, 'WZMOpFinDown', 880, gy + FR * (FH + 12) - 50, 80, 60, function()
      st.ftop = st.ftop + 1; st.fi = math.min(n, st.fi + FC); PCO.build()
    end)
    ph.text(o, 'v', 880, gy + FR * (FH + 12) - 46, 80, 48, 40, PCO.WHITE, LUI.Alignment.Center)
  end
  ph.rect(o, -1200, 488, 2400, 52, PCO.DARK, 0.85)
  ph.text(o, 'A 装备        方向键 终结技        B 干员        LB/RB 页签', -660, 500, 1600, 28, 22, 14540253)
  st.focusId = 'WZMOpFin' .. (st.fi - st.ftop * FC)
  PCO.hit(o, 'WZMBack', -930, 470, 240, 60, function() PCO.event('B') end)
  ph.text(o, 'BACK', -930, 482, 240, 34, 26, PCO.WHITE, LUI.Alignment.Center)
  menu:addElement(o)
  st.menu.__labPcOps = o
  local hub = (ph.cur and ph.cur.root) or nil
  if hub and ph.cur.menu == menu then
    st.hubRoot = hub
    pcall(hub.SetAlpha, hub, 0)
  end
  PCO.pinWait(menu)
  PCO.ring()
  local sk = PCO.opSkins(op)
  local cur = PCO.eqSkin(op)
  st.eqSkinRef = cur
  local s
  for _, x in ipairs(sk) do if x.ref == cur then s = x end end
  PCO.preview(op, s or sk[1])
  return o
end

-- ---------------------------------------------------------------- 每拍
-- 由 M.pcOpsTick(menu) 或自注册的 Lab.tick('pcops') 调；返回 true = 页面还开着。
function PCO.tick(menu)
  local st = PCO.cur
  if not st then return false end
  PCO.ticks = PCO.ticks + 1
  if menu ~= nil and st.menu ~= menu then PCO.drop(menu) return false end
  if PCO.ticks % 5 == 0 then
    -- 树被引擎拆掉时 getParent() 就是 nil：只丢我们自己的引用，绝不对旧控件调原生方法
    if st.root and not PCO.alive(st.root) then PCO.drop(nil) return false end
    -- 大厅没了（换风格 / 换菜单）：本页必须跟着走，否则会盖在手机版大厅上
    if st.hubRoot and not PCO.alive(st.hubRoot) then PCO.close(st.menu) return false end
    if not PCO.onStack(st.menu) then PCO.close(st.menu) return false end
    PCO.pinWait(st.menu)
  end
  -- 3D 预览防抖：焦点停 8 拍才真的换模型（老外 G.opPrevTick，gfx:4119-4124）
  local w = PCO.prevWant
  if w then
    if not st.root then
      PCO.prevWant = nil
    else
      w.n = w.n + 1
      if w.n >= 8 then
        PCO.prevWant = nil
        PCO.prevKey = w.key
        pcall(PCO.show, st.menu, w.head, w.body)
      end
    end
  end
  return true
end

-- 自注册到泵的到期表：即使集成方忘了在 labHookTick 里调 M.pcOpsTick，预览与关页也照跑。
-- 名字固定（Lab.tick.add 按名字替换），chunk 重推不会重复执行。返回值必须是 nil：
-- 泵把非空返回值当成要交回桥的字符串。
function PCO.pumpTick()
  -- 页面没开时泵仍会每拍调到这里：先判空，省掉这次不会改任何状态的 pcall。
  if not PCO.cur then return nil end
  local ok, err = pcall(PCO.tick, nil)
  if ok then return nil end
  rawset(_G, 'ProjectWZMPageError', 'pcops-tick:' .. tostring(err))
  PCO.logAdd('tick error: ' .. tostring(err))
  pcall(PCO.close, nil)
  return nil
end

-- ---------------------------------------------------------------- 页内按键
-- 老外 opEvent（gfx:4341-4378）。字母表：A/E 确认、B 返回、< > 干员、U/D 皮肤、
-- Y 终结技、l/r（LT/RT）阵营、L/R（LB/RB）主页签、w/W 滚轮（grid 左右、其它上下）。
-- 返回 true = 本页吃掉了这个键（供 WZMPcHubNav / PH.navTick 决定要不要继续转发）。
function PCO.event(k)
  local st = PCO.cur
  if not st or not st.root then return false end
  if type(k) ~= 'string' or k == '' then return false end
  if k == 'w' or k == 'W' then
    if st.mode == 'grid' then k = (k == 'w') and '<' or '>' else k = (k == 'w') and 'U' or 'D' end
    if st.mode == 'skin' and k == 'D' then
      local op0 = PCO.opList(st.side)[st.idx]
      if op0 and (st.sidx or 1) >= #PCO.opSkins(op0) then return true end
    end
  end
  PCO.navShown = true
  -- LB / RB：主页签（上游在 opEvent 之前处理，gfx:5693）
  if k == 'L' or k == 'R' then
    PCO.tabGo(k == 'R' and 4 or 2)
    return true
  end
  if k == 'S' or k == 'T' or k == 'X' then return false end   -- 大厅/其它页的动作，不抢
  local list = PCO.opList(st.side)
  local n = #list
  if st.mode == 'fin' then
    local op = list[st.idx]
    local l = op and PCO.opExecs(op) or {}
    if k == 'B' or k == 'Y' then
      st.mode = 'grid'; st.sidx = nil; PCO.build(); return true
    end
    if k == 'A' or k == 'E' then
      local e = op and l[st.fi]
      if e then PCO.equipExecRefresh(op, e) else PCO.build() end
      return true
    end
    if k == 'l' or k == 'r' then return true end
    local d = (k == '<' and -1) or (k == '>' and 1) or (k == 'U' and -PCO.FC) or (k == 'D' and PCO.FC) or 0
    if d ~= 0 and #l > 0 then
      local i = st.fi + d
      if i >= 1 and i <= #l then st.fi = i; PCO.build() end
      return true
    end
    return false
  end
  if k == 'Y' and list[st.idx] then PCO.finOpen(); return true end
  if (k == 'l' or k == 'r') and st.side == 2 then return true end
  if k == 'l' or k == 'r' then
    local s = (k == 'l') and 0 or 1
    if s ~= st.side then PCO.pickSide(s) end
    return true
  end
  if st.mode == 'skin' then
    local op = list[st.idx]
    local sk = op and PCO.opSkins(op) or {}
    if k == 'B' then st.mode = 'grid'; st.sidx = nil; PCO.build(); return true end
    if k == 'A' or k == 'E' then
      local s = sk[st.sidx]
      if s then PCO.equipSkinRefresh(op, s) else PCO.build() end
      return true
    end
    if k == 'D' and (st.sidx or 1) >= #sk then
      st.mode = 'grid'; st.sidx = nil; PCO.build(); return true
    end
    local d = (k == 'U' and -1) or (k == 'D' and 1) or 0
    if d ~= 0 and #sk > 0 then
      local prev = st.sidx
      local nextIdx = math.max(1, math.min(#sk, (prev or 1) + d))
      st.sidx = nextIdx
      if nextIdx ~= prev then PCO.build() end
      return true
    end
    return false
  end
  if k == 'B' then PCO.close(st.menu); return true end
  if k == 'A' or k == 'E' then
    local op0 = list[st.idx]
    if op0 then PCO.equipOpRefresh(op0) end
    return true
  end
  if k == 'U' then
    if list[st.idx] and #PCO.opSkins(list[st.idx]) > 0 then
      st.mode = 'skin'; PCO.build()
    end
    return true
  end
  local d = (k == '<' and -1) or (k == '>' and 1) or 0
  if d == 0 or n == 0 then return false end
  local i = st.idx + d
  if i < 1 or i > n then return true end
  st.idx = i; st.sidx = nil; st.stop = 1
  PCO.build()
  return true
end

-- ============================================================================
-- 导出：M 是本 chunk 的模块表；PH.* 是 part_pchub 的手柄/预览接口位（P2 的 navTick
-- 若已经存在，可以按 PH.opsEvent(k) 转发；返回 true 表示本页吃掉这个键）。
-- ============================================================================
M.buildOperators = function(menu, deps) return PCO.open(menu, deps) end
M.pcOpsOpen = function(menu, deps) return PCO.open(menu, deps) end
M.pcOpsClose = function(menu) return PCO.close(menu) end
M.pcOpsTick = function(menu) return PCO.tick(menu) end
M.pcOpsOnPad = function(k) return PCO.event(k) end
M.pcOpsEvent = function(k) return PCO.event(k) end
M.pcOpsIsOpen = function() return PCO.cur ~= nil end
M.pcOpsLog = function() return table.concat(PCO.log, '\n') end

do
  local ph = PCO.ph()
  if ph then
    ph.opsEvent = PCO.event
    ph.pcOpsEvent = PCO.event
    ph.pcOpsTick = PCO.tick
    ph.pcOpsOpen = PCO.open
    ph.pcOpsClose = PCO.close
  end
  local Lab = rawget(_G, 'Lab')
  if type(Lab) == 'table' and type(Lab.tick) == 'table' and type(Lab.tick.add) == 'function' then
    pcall(Lab.tick.add, 'pcops', PCO.pumpTick)
  end
end

-- ==================== part_pcloadout.lua ====================
-- ============================================================================
-- part_pcloadout.lua —— PC 版 WEAPONS / LOADOUTS 页（自绘独立 overlay）
-- ----------------------------------------------------------------------------
-- 来源：otherwzm 202612171155 gfx.lua 4382-5200 的 LOADOUTS 段（证据：static，逐行对照）。
--   loBuild / loUpdate          4436-4586  整页：10 套配装 + 主/副武器 + 战术/致命/战地升级 + 技能 + 连杀
--   pkBuildW / pkOpen / pkEvent 4833-4995  选择器（武器列表 / 装备 / 技能 / 连杀）
--   loPerks / perkSet / perkMat / perkSync 4654-4753 / 5093-5097
--     —— 必须用 1155 的 perk package 逻辑（含 [perkshare] 第 10 个共享包修复），
--        不能用 11130 的 pkgPerks 直写，否则 5 个自定义技能包用满后改不了。
--   loData / wName / wImg / eqInfo / perkInfo / superInfo / streakInfo 4383-4409
--
-- 路线：REPORT §7 P5 的 (b) 自绘独立页 —— 不叠原生 MobileCustomizationHub，
-- 不动原生 Gear Up 菜单，只读 LOADOUT / PLAYER_DATA，写回也只用游戏自己的接口。
-- 因此在任何菜单重建/返回路径上都不会出现「镜像整棵树再写回」（PITFALLS #5）。
--
-- 坐标/缩放：沿用 part_pchub 的 PH.rect/text/hit/img 与 px()（不加 YOFF、不加 TS），
-- 与上游 1920x1080 绝对坐标同一套；本包 uiScale 仍然生效。
-- 本文件只新增 1 个 chunk 级 local（PLN），其余全部挂在 PLN / M / PH 上。
--
-- 已明确拿掉（正式版可后续补）：
--   * 原生 Gear Up 的下拉（模式/配装切换）与 hubIdx 反推 —— 自绘页不需要，
--     也不能安全驱动隐藏的原生下拉；
--   * Gunsmith 交叉跳转 —— 需要原生 MobileGunsmithTabsMenu 的 scopedData，
--     不属于本页；主/副武器只提供基础武器选择（WEAPON.EquipBaseWeapon）；
--   * 局内 MobileIngameLoadoutSelection 选择器 —— 不在大厅，风险高，未搬。
--
-- 数据写入点（全部是游戏自己的接口，证据：上游原文）：
--   武器   WEAPON.EquipBaseWeapon(lo.weaponSetups[slot], ref)
--   装备   EQUIPMENT.SetEquippedEquipment(0, loIndex, slot, ref)
--          + lo.equipmentSetups[slot].equipment:set(ref)（原生接口没写进去时）
--   战地   lo.fieldUpgrades[0]:set(ref)
--   技能   perkSet（package + loadoutPerks/extraPerks 记录，见下）
--   连杀   PLAYER_DATA.IO(0, statsGroup).squadMembers.killstreakSetups[k-1].killstreak:set(ref)
-- ============================================================================
local PLN = {
  NLO = 10,                 -- 上游 local NLO=10（gfx:4381）
  SHI = 9,                  -- [perkshare] 第 10 个自定义技能包（index 9）是共享包（gfx:4673）
  ticks = 0,
  loCur = 1,                -- 当前编辑的配装（1..10），只存在本页状态里
  wimg = {},                -- 武器图片缓存：ref -> material / false
  wclsmap = nil,            -- 武器类别 code -> 中文名（WCLS 的不变映射）
  wtabs = nil,              -- 选择器武器页签（按 wList 一次性生成）
  wfilt = nil,              -- 选择器按类别过滤后的列表缓存
  wcache = nil,             -- 武器列表缓存
  ecache = {},              -- 装备列表缓存：slot -> list
  fcache = nil,             -- 战地升级列表缓存
  pcache = nil,             -- 技能列表缓存
  scache = nil,             -- 连杀列表缓存
  smap = nil,               -- 连杀 ref -> {name,img}
  msg = nil,                -- 底部提示（12 秒后清）
  pmLast = nil,             -- perkSync 的「上次同步的 group/配装」
  nowFn = nil,              -- Engine.GetMilliseconds（首次成功后缓存，热路径不再建闭包）
  rects = nil,              -- 构建期临时：槽位矩形（focus 框用）
}

-- 配色沿用 part_pchub（本包色系；上游 ACCENT=15000660 / PANEL=1579290 / GREY=10066329）
PLN.ACCENT = PH.ACCENT
PLN.DARK   = PH.DARK
PLN.PANEL  = PH.PANEL
PLN.GREY   = PH.GREY
PLN.TXT    = C_TXT
PLN.HILITE = PH.HILITE
PLN.RED    = PH.HINTCOL
PLN.TILE   = 0x282828       -- 上游 2631720 = 0x282828（选中行 / 技能格底）
PLN.LINE   = 0x263238       -- 未选中的细边框

-- 上游 WCLS（gfx:4586）；class 码来自武器 base ref 的 _xx_ 段。
PLN.WCLS = {
  { 'ar', '突击步枪' }, { 'sm', '冲锋枪' }, { 'sh', '霰弹枪' },
  { 'lm', '轻机枪' }, { 'br', '战斗步枪' }, { 'dm', '射手步枪' },
  { 'sn', '狙击枪' }, { 'pi', '手枪' }, { 'la', '发射器' }, { 'me', '近战' },
}

-- 装备 ref 的中文名（EQUIPMENT.GetName 在离线档案里可能给 hash / nil 时的显示名）。
-- ref 全部来自上游 eqList 的 ORDER 表（gfx:4620-4621），不是编造。
PLN.EQN = {
  equip_frag = '破片手雷', equip_semtex = '粘性手雷', equip_molotov = '燃烧瓶',
  equip_thermite = '铝热剂', equip_c4 = 'C4 炸药', equip_claymore = '阔剑地雷',
  equip_at_mine = '反坦克地雷', equip_bunkerbuster = '破门炸药', equip_throwing_knife = '飞刀',
  equip_flash = '闪光弹', equip_concussion = '震撼弹', equip_smoke = '烟雾弹',
  equip_shockstick = '电击棍', equip_decoy = '诱饵弹', equip_binoculars = '望远镜',
  equip_adrenaline = '肾上腺素', equip_hb_sensor = '心跳感应器',
  equip_snapshot_grenade = '快照手雷', equip_gas_grenade = '毒气弹',
}
PLN.LETHAL = {
  'equip_frag', 'equip_semtex', 'equip_molotov', 'equip_thermite', 'equip_c4',
  'equip_claymore', 'equip_at_mine', 'equip_bunkerbuster', 'equip_throwing_knife',
}
PLN.TACTICAL = {
  'equip_flash', 'equip_concussion', 'equip_smoke', 'equip_shockstick', 'equip_decoy',
  'equip_binoculars', 'equip_adrenaline', 'equip_hb_sensor', 'equip_snapshot_grenade',
  'equip_gas_grenade',
}
PLN.PTL = { '基础技能 1', '基础技能 2', '奖励技能', '终极技能' }
PLN.SLOTS = { 'w1', 'w2', 'tac', 'lethal', 'field', 'p1', 'p2', 'p3', 'p4', 's1', 's2', 's3' }

-- ---------------------------------------------------------------- 小工具
-- 读引擎数据一律 pcall（可选 API / 离线档案可能没有）；写回只在动作里直接调，
-- 由 PH.hit / PLN.event 这层 UI 入口记录错误，不用 pcall 把写失败吞掉。
function PLN.get(fn, ...)
  local ok, v = pcall(fn, ...)
  if ok then return v end
  return nil
end

function PLN.clean(v)
  v = tostring(v or '')
  if v:find('xhash', 1, true) or v:sub(1, 1) == '@' then return '' end
  return v
end

function PLN.U(s)
  return string.upper(s or '')
end

-- 上游 L()（gfx:3993-3997）：只对像本地化 key 的串调 LocalizeString。
function PLN.L(s)
  s = PLN.clean(s)
  if s == '' then return '' end
  if s:find('/', 1, true) or (s:find('_', 1, true) and not s:find(' ', 1, true)) then
    if type(LocalizeString) == 'function' then
      local v = PLN.clean(PLN.get(LocalizeString, s))
      if v ~= '' then s = v end
    end
  end
  return s
end

function PLN.nowMs()
  local f = PLN.nowFn
  if not f then
    local ok, v = pcall(PLN._nowFn)
    if ok and type(v) == 'function' then
      f = v
      PLN.nowFn = f
    end
  end
  if f then
    local ok, v = pcall(f)
    v = ok and tonumber(v) or nil
    if v then return v end
  end
  return (tonumber(os.time()) or 0) * 1000
end

function PLN._nowFn() return Engine.GetMilliseconds end

-- ---------------------------------------------------------------- 绘制原语
function PLN.setT(e, v)
  v = v or ''
  if e and e._wzmT ~= v then e._wzmT = v; pcall(e.setText, e, v) end
end

function PLN.setC(e, c)
  if e and e._wzmC ~= c then e._wzmC = c; pcall(e.SetRGBFromInt, e, c) end
end

function PLN.setA(e, a)
  if e and e._wzmA ~= a then e._wzmA = a; pcall(e.SetAlpha, e, a) end
end

function PLN.img(p, mat, x, y, w, h)
  local e = LUI.UIImage.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  local ok = type(mat) == 'string' and mat ~= ''
  if ok then
    local rok, rm = pcall(RegisterMaterial, mat)
    ok = rok and pcall(e.setImage, e, rm) or false
  end
  if not ok then e:SetAlpha(0) end
  e._wzmImg = ok and mat or nil
  p:addElement(e)
  return e
end

function PLN.setImg(e, mat)
  if not e or e._wzmImg == mat then return end
  e._wzmImg = mat
  local ok = type(mat) == 'string' and mat ~= ''
  if ok then
    local rok, rm = pcall(RegisterMaterial, mat)
    ok = rok and pcall(e.setImage, e, rm) or false
  end
  pcall(e.SetAlpha, e, ok and 1 or 0)
end

-- 全屏透明按钮：挡住下面 hub 的点击区（页面上没有控件的地方不能透传到大厅）。
function PLN.stopClick() return true end

function PLN.block(p, id)
  local e = LUI.UIButton.new()
  e.id = id or 'WZMLoBlock'
  e:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  e:registerEventHandler('button_action', PLN.stopClick)
  e:registerEventHandler('button_action_disable', PLN.stopClick)
  p:addElement(e)
  return e
end

function PLN.setBar(b, x, y, w, h)
  if not b then return end
  b:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
end

-- ---------------------------------------------------------------- 大厅根
-- 上游页面把原生 Gear Up 整个盖住；这里盖的是我们自己的 PC hub 根（同一棵 menu 上）。
-- 只 SetAlpha(0)，不动 hub 的输入/树；关页时还原成 1，hub 仍然由 PH.tick 维护。
function PLN.hideHub(menu)
  local ph = PH and PH.cur or nil
  if ph and ph.menu == menu and ph.root then
    pcall(ph.root.SetAlpha, ph.root, 0)
    return ph.root
  end
  return nil
end

function PLN.showHub(menu, root)
  local ph = PH and PH.cur or nil
  if ph and ph.menu == menu and ph.root then
    pcall(ph.root.SetAlpha, ph.root, 1)
  end
  if root and (not ph or ph.root ~= root) then
    pcall(root.SetAlpha, root, 1)
  end
end

-- ---------------------------------------------------------------- 数据：配装
function PLN.statsGroup()
  local lo = rawget(_G, 'LOADOUT')
  local f = type(lo) == 'table' and lo.GetLoadoutStatsGroup or nil
  if type(f) == 'function' then
    local ok, v = pcall(f)
    v = ok and tonumber(v) or nil
    if v then return v end
  end
  return 3
end

function PLN.isBR()
  return PLN.statsGroup() == 6
end

-- 上游 loData（gfx:4383）：LOADOUT.GetLoadoutPlayerData 返回的是玩家数据 userdata。
function PLN.loData(i)
  local lo = rawget(_G, 'LOADOUT')
  local f = type(lo) == 'table' and lo.GetLoadoutPlayerData or nil
  if type(f) ~= 'function' then return nil end
  local ok, v = pcall(f, 0, i - 1)
  if ok then return v end
  return nil
end

function PLN.nameOf(lo, i)
  local n = PLN.clean(PLN.get(PLN._nameVal, lo))
  if n == '' then n = '配 装 ' .. i end
  return n
end

function PLN._nameVal(lo) return lo.name:get() end

function PLN.wRef(lo, s)
  return PLN.get(PLN._wRefVal, lo, s)
end

function PLN._wRefVal(lo, s) return lo.weaponSetups[s].weapon:get() end

function PLN.wName(lo, s)
  if not lo then return '' end
  local n = PLN.clean(PLN.get(PLN._wNameVal, lo, s))
  if n == '' then
    local ref = PLN.wRef(lo, s)
    if type(ref) == 'string' and ref ~= '' and ref ~= 'none' then n = ref:gsub('_mp$', '') end
  end
  return PLN.U(n)
end

function PLN._wNameVal(lo, s) return WEAPON.GetWeaponNameFromWeaponSetup(lo.weaponSetups[s]) end

function PLN.wClass(lo, s)
  local ref = PLN.wRef(lo, s)
  if type(ref) ~= 'string' then return '' end
  local cls = ref:match('_(%a%a)_%w+$')
  if not cls then return '' end
  local m = PLN.wclsmap
  if not m then
    m = {}
    for _, c in ipairs(PLN.WCLS) do m[c[1]] = c[2] end
    PLN.wclsmap = m
  end
  return m[cls] or ''
end

-- 上游 wImg（gfx:4388-4399）：优先 progression 彩色侧视图，其次 HUD 剪影；white/透明当没有。
function PLN.wImg(lo, s)
  local ref = PLN.wRef(lo, s)
  if type(ref) ~= 'string' or ref == '' or ref == 'none' then return nil end
  local m = PLN.wimg[ref]
  if m == nil then
    m = PLN.get(PLN._progImg, ref)
    if type(m) ~= 'string' or m == '' or m == 'ui_shared_transparent' or m == 'white' then
      m = PLN.get(PLN._wImage, ref)
    end
    if type(m) ~= 'string' or m == 'white' or m == 'ui_shared_transparent' then m = false end
    PLN.wimg[ref] = m
  end
  return m or nil
end

function PLN._progImg(ref) return WEAPON.GetProgressionImage(ref) end
function PLN._wImage(ref) return WEAPON.GetImage(ref) end

function PLN.eqRef(lo, s)
  return PLN.get(PLN._eqRefVal, lo, s)
end

function PLN._eqRefVal(lo, s) return lo.equipmentSetups[s].equipment:get() end

function PLN.fieldRef(lo)
  return PLN.get(PLN._fieldRefVal, lo)
end

function PLN._fieldRefVal(lo) return lo.fieldUpgrades[0]:get() end

function PLN.none(r)
  return r == nil or r == '' or r == 'none' or r == 'specialty_null'
end

function PLN.eqInfo(r)
  if PLN.none(r) then return '无', nil end
  local n = PLN.U(PLN.L(PLN.get(PLN._eqName, r)))
  if n == '' then n = PLN.EQN[r] or PLN.U(tostring(r)) end
  return n, PLN.get(PLN._eqImage, r)
end

function PLN._eqName(r) return EQUIPMENT.GetName(r) end
function PLN._eqImage(r) return EQUIPMENT.GetImage(r) end

function PLN.perkInfo(r)
  if PLN.none(r) then return '无', nil end
  local n = PLN.U(PLN.L(PLN.get(PLN._perkName, r)))
  if n == '' then n = PLN.U(tostring(r)) end
  return n, PLN.get(PLN._perkIcon, r)
end

function PLN._perkName(r) return PERK.GetNameByRef(r) end
function PLN._perkIcon(r) return PERK.GetIconByRef(r) end

function PLN.superInfo(r)
  if PLN.none(r) then return '无', nil end
  local n = PLN.U(PLN.L(PLN.get(PLN._superName, r)))
  if n == '' then n = PLN.U(tostring(r)) end
  return n
end

function PLN._superName(r) return SUPER.GetName(r) end
function PLN._superImage(r) return SUPER.GetImage(r) end

function PLN.streakInfo(r)
  if PLN.none(r) then return '无', nil end
  local b = PLN.get(PLN._streakBundle, r)
  if b then
    local n = PLN.U(PLN.L(PLN.get(PLN._streakName, b)))
    if n == '' then n = PLN.U(tostring(r)) end
    return n, PLN.get(PLN._streakIcon, b)
  end
  local m = PLN.streakMap()[r]
  if m then return m.name, m.img end
  return PLN.U(tostring(r)), nil
end

function PLN._streakBundle(r) return STREAK.GetBundleByRef(r) end
function PLN._streakName(b) return STREAK.GetName(b) end
function PLN._streakIcon(b) return STREAK.GetIcon(b) end

-- ---------------------------------------------------------------- 数据：列表
function PLN.wList()
  if PLN.wcache then return PLN.wcache end
  local rank = {}
  for i, c in ipairs(PLN.WCLS) do rank[c[1]] = i end
  local l, seen = {}, {}
  local all = PLN.get(PLN._allWeapons)
  for _, v in ipairs(type(all) == 'table' and all or {}) do
    local base
    pcall(function()
      for _, b in pairs(v.bundleData or {}) do
        if type(b) == 'string' and b ~= '' and not b:find('_mp$') then base = b end
      end
    end)
    local cls = base and base:match('_(%a%a)_%w+$')
    if base and cls and rank[cls] and not seen[base] then
      seen[base] = true
      local n = PLN.U(PLN.clean(PLN.get(PLN._wName, base)))
      if n == '' then n = PLN.U(base) end
      local m = PLN.get(PLN._progImg, base)
      if type(m) ~= 'string' or m == '' or m == 'white' or m == 'ui_shared_transparent' then
        m = PLN.get(PLN._wImage, base)
      end
      if m == 'white' then m = nil end
      l[#l + 1] = { ref = base, name = n, img = m, cls = cls, wide = true }
    end
  end
  if #l > 1 then
    local function less(a, b)
      if a.cls ~= b.cls then return rank[a.cls] < rank[b.cls] end
      return a.name < b.name
    end
    table.sort(l, less)
  end
  if #l > 0 then PLN.wcache = l end
  return l
end

-- 选择器每次翻页/换页签都会重建，武器页签与按类别过滤的列表只依赖 wList（已缓存），
-- 生成一次后复用，避免每页都重扫全部武器并新建临时表。
function PLN.wTabs()
  local all = PLN.wList()
  if #all == 0 then return { { nil, '全部' } } end
  if PLN.wtabs then return PLN.wtabs end
  local have = {}
  for _, w in ipairs(all) do have[w.cls] = true end
  local tabs = { { nil, '全部' } }
  for _, c in ipairs(PLN.WCLS) do if have[c[1]] then tabs[#tabs + 1] = { c[1], c[2] } end end
  PLN.wtabs = tabs
  return tabs
end

function PLN.wFilter(cls)
  local all = PLN.wList()
  if not cls then return all end
  if #all == 0 then return {} end
  local m = PLN.wfilt
  if not m then m = {}; PLN.wfilt = m end
  local l = m[cls]
  if not l then
    l = {}
    for _, w in ipairs(all) do if w.cls == cls then l[#l + 1] = w end end
    m[cls] = l
  end
  return l
end

function PLN._allWeapons() return WEAPON.GetAllWeapons(0) end
function PLN._wName(ref) return WEAPON.GetName(ref) end

-- 上游 eqList（gfx:4609-4628）：完整列表要原生装备菜单；这里用上游同一份 ORDER 表，
-- 只列标准战术/致命装备（ref 都是游戏真实 ref）。不为了读列表去改 EQUIPMENT 的当前槽。
function PLN.eqList(slot)
  if PLN.ecache[slot] then return PLN.ecache[slot] end
  local src = (tonumber(slot) == 1) and PLN.TACTICAL or PLN.LETHAL
  local l = {}
  for _, r in ipairs(src) do
    local n, img = PLN.eqInfo(r)
    if n == '' or n == '无' then n = PLN.EQN[r] or r end
    l[#l + 1] = { ref = r, name = n, img = img }
  end
  PLN.ecache[slot] = l
  return l
end

function PLN.fuList()
  if PLN.fcache then return PLN.fcache end
  local d = PLN.get(PLN._allFieldUpgrades)
  local l = {}
  for _, v in ipairs(type(d) == 'table' and d or {}) do
    local ref = v.ref
    if type(ref) == 'string' and ref ~= '' then
      l[#l + 1] = { ref = ref, name = PLN.superInfo(ref), img = PLN.get(PLN._superImage, ref) }
    end
  end
  if #l > 0 then PLN.fcache = l end
  return l
end

function PLN._allFieldUpgrades() return SUPER.GetAllFieldUpgrades(0) end

-- 上游 perkAll（gfx:4636-4653）：按 type 1/2/3 过滤，只收真正的技能图标。
function PLN.perkAll()
  if PLN.pcache then return PLN.pcache end
  local l, seen = {}, {}
  for i = 0, 250 do
    local ok, r = pcall(PERK.GetBundleRefForIndex, i)
    if not ok or r == nil then
      if i > 40 then break end
    elseif type(r) == 'string' and not PLN.none(r) and not seen[r] then
      seen[r] = true
      local ic = PLN.get(PLN._perkIcon, r)
      local ty = tonumber(PLN.get(PLN._perkType, r))
      if type(ic) == 'string' and ic:find('mgl_ui_icon_perks', 1, true) and ty and ty >= 1 and ty <= 3 then
        l[#l + 1] = { ref = r, name = PLN.perkInfo(r), img = ic, ty = ty }
      end
    end
  end
  table.sort(l, function(a, b)
    if a.ty ~= b.ty then return a.ty < b.ty end
    return a.name < b.name
  end)
  if #l > 0 then PLN.pcache = l end
  return l
end

function PLN._perkType(r) return PERK.GetTypeByRef(r) end

function PLN.streakList()
  if PLN.scache then return PLN.scache end
  local d = PLN.get(PLN._allStreaks)
  local l = {}
  for _, v in ipairs(type(d) == 'table' and d or {}) do
    local ref = v.ref
    if type(ref) == 'string' and ref ~= '' then
      local n = PLN.U(PLN.L(v.name))
      if n == '' then n = PLN.U(ref) end
      l[#l + 1] = { ref = ref, name = n, img = v.icon, sub = v.kills and (tostring(v.kills) .. ' 杀') or nil }
    end
  end
  if #l > 0 then PLN.scache = l end
  return l
end

function PLN._allStreaks() return STREAK.GetStreaksData(0) end

function PLN.streakMap()
  if PLN.smap then return PLN.smap end
  local m = {}
  for _, it in ipairs(PLN.streakList()) do m[it.ref] = { name = it.name, img = it.img } end
  PLN.smap = m
  return m
end

-- ---------------------------------------------------------------- 技能包（1155 原文）
-- 技能不是「4 个 ref 槽」而是一个 package：loadouts[i].equippedPerkPackageIndex
-- 0..4 = 游戏默认包，5..9 = 5 个自定义包（customPerkPackage[0..4].perks[0..3]）。
-- [perkshare] 全占满后第 10 个（index 9）叫 SHARED：没有自己包的配装用它，
-- 自己的 4 个技能记在 loadoutPerks[0..2] + extraPerks[0]；选中哪套就把哪套写进共享包（perkMat）。
-- 对局内只有 package 生效，loadoutPerks / extraPerks 被忽略（上游注释 gfx:4654-4673）。
function PLN.perkPd()
  return PLAYER_DATA.IO(0, PLN.statsGroup())
end

function PLN.pkgIdx(lo)
  return tonumber(PLN.get(PLN._pkgIdxVal, lo)) or 0
end

function PLN._pkgIdxVal(lo) return lo.equippedPerkPackageIndex:get() end

function PLN.pkgPerks(idx)
  local t = {}
  local ok, d
  if idx >= 5 then ok, d = pcall(PERK.GetPerkPackageDataFromPlayerData, 0, idx - 5)
  else ok, d = pcall(PERK.GetPerkPackageData, 0, idx) end
  if ok and type(d) == 'table' and type(d.perks) == 'table' then
    for k = 1, 4 do t[k] = d.perks[k] end
  end
  return t
end

function PLN.perkShared()
  return PLN.get(PLN._sharedName) == 'SHARED'
end

function PLN._sharedName()
  return PLN.perkPd().customPerkPackage[PLN.SHI - 5].name:get()
end

function PLN.recNode(lo, q)
  if q <= 3 then return lo.loadoutPerks[q - 1] end
  return lo.extraPerks[0]
end

function PLN._recVal(lo, q)
  local n = q <= 3 and lo.loadoutPerks[q - 1] or lo.extraPerks[0]
  return n:get()
end

function PLN.recGet(lo)
  local t = {}
  for q = 1, 4 do t[q] = PLN.get(PLN._recVal, lo, q) end
  return t
end

function PLN.recSet(lo, t)
  for q = 1, 4 do
    local n = PLN.recNode(lo, q)
    local v = t[q] or 'specialty_null'
    if n and PLN.get(n.get, n) ~= v then n:set(v) end
  end
end

function PLN.loPerks(lo)
  local x = PLN.pkgIdx(lo)
  if x == PLN.SHI and PLN.perkShared() then return PLN.recGet(lo) end
  return PLN.pkgPerks(x)
end

-- 共享包 = 当前选中配装的技能（perkSync 每次选中变化调一次）。
function PLN.perkMat(i)
  local lo = i and PLN.loData(i)
  if not lo or PLN.pkgIdx(lo) ~= PLN.SHI or not PLN.perkShared() then return false end
  local t = PLN.recGet(lo)
  local pk = PLN.perkPd().customPerkPackage[PLN.SHI - 5].perks
  local n = 0
  for q = 1, 4 do
    local v = t[q] or 'specialty_null'
    if pk[q - 1]:get() ~= v then pk[q - 1]:set(v); n = n + 1 end
  end
  if n > 0 then PLN.say('共享技能包已同步：配装 ' .. i) end
  return true
end

-- 上游 perkSet（gfx:4689-4753）逐行移植。
function PLN.perkSet(lo, k, ref)
  local grp = PLN.statsGroup()
  local pd = PLAYER_DATA.IO(0, grp)
  local want = PLN.loPerks(lo)
  want[k] = ref
  local sh = PLN.perkShared()
  local last = sh and 3 or 4
  local function same(t)
    for j = 1, 4 do if t[j] ~= want[j] then return false end end
    return true
  end
  local function cust(j)
    local t = {}
    for q = 1, 4 do t[q] = PLN.get(function() return pd.customPerkPackage[j].perks[q - 1]:get() end) end
    return t
  end
  local mine = PLN.pkgIdx(lo)
  local me = PLN.loCur or 1
  -- 用编号区分配装：loData() 每次给新对象，`l ~= lo` 会把被编辑的这套算成自己包的使用者。
  local function count()
    local u = {}
    for i = 0, PLN.NLO - 1 do
      local l = PLN.loData(i + 1)
      if l and i + 1 ~= me then
        local x = PLN.pkgIdx(l)
        u[x] = (u[x] or 0) + 1
      end
    end
    return u
  end
  local users = count()
  local pick
  local defs = {}
  for i = 0, 4 do
    local ok, d = pcall(PERK.GetDefaultPerkPackageForIndex, i)
    if ok and type(d) == 'table' and type(d.perks) == 'table' then
      defs[i] = { d.perks[1], d.perks[2], d.perks[3], d.perks[4] }
      if same(defs[i]) then pick = i end
    end
  end
  if not pick then
    for j = 0, last do if same(cust(j)) then pick = 5 + j end end
  end
  local function own() return mine >= 5 and mine <= 5 + last and not users[mine] end
  if not pick and not own() then
    local free = false
    for j = 0, last do if not users[5 + j] then free = true end end
    if not free then
      -- 没有空包：把「与默认包相同」或「两套自定义完全相同」的包并掉，不改任何配装的技能。
      local function eq(a, b)
        for q = 1, 4 do if a[q] ~= b[q] then return false end end
        return true
      end
      local cs, remap, any = {}, {}, false
      for j = 0, last do cs[j] = cust(j) end
      for j = 0, last do
        for i = 0, 4 do
          if not remap[5 + j] and defs[i] and eq(cs[j], defs[i]) then remap[5 + j] = i end
        end
        for j2 = 0, j - 1 do
          if not remap[5 + j] and not remap[5 + j2] and eq(cs[j], cs[j2]) then remap[5 + j] = 5 + j2 end
        end
        if remap[5 + j] then any = true end
      end
      if any then
        local n = 0
        for i = 0, PLN.NLO - 1 do
          local l = PLN.loData(i + 1)
          if l then
            local x = PLN.pkgIdx(l)
            if remap[x] then l.equippedPerkPackageIndex:set(remap[x]); n = n + 1 end
          end
        end
        users = count()
        mine = PLN.pkgIdx(lo)
      end
    end
  end
  if not pick then
    local slot
    if own() then slot = mine - 5 end
    if not slot then
      for j = 0, last do if not users[5 + j] then slot = j break end end
    end
    if slot then
      for q = 1, 4 do pd.customPerkPackage[slot].perks[q - 1]:set(want[q] or 'specialty_null') end
      pd.customPerkPackage[slot].name:set('CUSTOM ' .. (slot + 1))
      pick = 5 + slot
    else
      -- [perkshare] 所有包都被占了：最后一个变成共享包，原先用它的配装把包里的技能带走。
      if not sh then
        local c = cust(PLN.SHI - 5)
        for i = 1, PLN.NLO do
          local l = PLN.loData(i)
          if l and PLN.pkgIdx(l) == PLN.SHI then PLN.recSet(l, c) end
        end
        pd.customPerkPackage[PLN.SHI - 5].name:set('SHARED')
        sh = true
      end
      pick = PLN.SHI
      PLN.msg = { t = '所有自定义技能包已占满：本套技能在对局开始时生效；局内切换配装不会重新加载技能', at = PLN.nowMs() }
    end
  end
  lo.equippedPerkPackageIndex:set(pick)
  PLN.recSet(lo, want)
  if sh then
    if pick == PLN.SHI then PLN.perkMat(me)
    elseif not users[PLN.SHI] then pd.customPerkPackage[PLN.SHI - 5].name:set('CUSTOM ' .. (PLN.SHI - 4)) end
  end
  return true, 'package ' .. pick
end

-- 上游 perkSync（gfx:5093-5097）：页面打开且不在局内时，共享包跟随当前选中配装。
function PLN.perkSync(grp0)
  local st = PLN.cur
  if not st then PLN.pmLast = nil return end
  local ig = false
  local cond = rawget(_G, 'CONDITIONS')
  if type(cond) == 'table' and type(cond.InGame) == 'function' then
    local ok, v = pcall(cond.InGame)
    ig = ok and v and true or false
  end
  if ig then PLN.pmLast = nil return end
  local i = PLN.loCur or 1
  -- 数字键代替每拍拼 'group/i' 字符串（i 只到 10，乘 16 不会撞 key）。
  local key = (grp0 or PLN.statsGroup()) * 16 + i
  if key ~= PLN.pmLast then
    PLN.pmLast = key
    PLN.perkMat(i)
  end
end

-- ---------------------------------------------------------------- 提示行
function PLN.say(t)
  local s = tostring(t or '')
  local m = PLN.msg
  if m then m.t = s; m.at = PLN.nowMs()
  else m = { t = s, at = PLN.nowMs() }; PLN.msg = m end
  local st = PLN.cur
  if st and st.msg then PLN.setT(st.msg, s) end
end

function PLN.msgTick()
  local st = PLN.cur
  if not st or not st.msg then return end
  local m = PLN.msg
  if not m then PLN.setT(st.msg, '') return end
  if m.at and PLN.nowMs() - m.at > 12000 then
    PLN.msg = nil
    PLN.setT(st.msg, '')
  else
    PLN.setT(st.msg, m.t)
  end
end

-- ---------------------------------------------------------------- 页面
function PLN.card(p, id, x, y, w, h, label, act)
  PH.rect(p, x, y, w, h, PH.PANEL, 0.95)
  PH.text(p, label, x + 16, y + 6, w - 32, 22, 17, PH.GREY)
  if act then PH.hit(p, id, x, y, w, h, act) end
end

function PLN.slot(p, id, x, y, w, h, label, act, focusId)
  PLN.card(p, id, x, y, w, h, label, act)
  if PLN.rects and focusId then PLN.rects[focusId] = { x, y, w, h } end
end

function PLN.playerName(deps)
  if type(deps.name) == 'function' then
    local v = PLN.get(deps.name)
    if type(v) == 'string' and v ~= '' then return PLN.U(v) end
  end
  local v = PLN.get(function() return Lobby.GetLobbyHostGamertag(0) end)
  v = PLN.clean(v)
  if v ~= '' and not v:find('xhash', 1, true) then return PLN.U(v:gsub('%(.*$', '')) end
  return '玩 家'
end

function PLN.groupLabel(grp)
  local g = grp or PLN.statsGroup()
  return g == 6 and '大 逃 杀 配 装' or '多 人 对 战 配 装'
end

function PLN.tabTo(n)
  local st = PLN.cur
  if not st then return end
  local d = st.deps or {}
  if n == 1 then PLN.close(st.menu) return end
  if n == 2 then PLN.refresh(true) return end
  if n == 3 then
    PLN.close(st.menu)
    if type(d.openOperators) == 'function' then d.openOperators() end
    return
  end
  if n == 4 then
    PLN.close(st.menu)
    if type(d.openBarracks) == 'function' then d.openBarracks() end
    return
  end
end

function PLN.build(menu, deps)
  if not menu then return false end
  if type(deps) ~= 'table' then deps = {} end
  if PLN.cur then PLN.close(menu) end
  local st = { menu = menu, deps = deps, focus = 'w1' }
  PLN.rects = {}
  PLN.loCur = tonumber(PLN.loCur) or 1
  if PLN.loCur < 1 then PLN.loCur = 1 elseif PLN.loCur > PLN.NLO then PLN.loCur = PLN.NLO end
  PLN.pmLast = nil
  PLN.msg = nil
  local o = fullscreen()
  o.id = 'WZMLoadouts'
  o:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  PH.rect(o, -1200, -540, 2400, 1080, 0x000000, 0.86)
  PLN.block(o, 'WZMLoBlock')
  -- 顶栏（与 hub 的 tabBar 同一套几何；武器页是第 2 个 tab）
  PH.rect(o, -1200, -540, 2400, 86, 0x0B0A0A, 0.95)
  PH.rect(o, -1200, -456, 2400, 4, PH.ACCENT, 1)
  PH.text(o, '配 装', -930, -515, 420, 36, 30, PH.ACCENT)
  local tabs = { '对战', '武器', '干员', '兵营' }
  local tw = 18 * (#tabs - 1)
  for i = 1, #tabs do tw = tw + PH.TABW[i] end
  local x = -math.floor(tw / 2)
  for i = 1, #tabs do
    local w = PH.TABW[i]
    PH.text(o, tabs[i], x, -514, w, 34, 28, i == 2 and 0xFFFFFF or PH.GREY, LUI.Alignment.Center)
    if i == 2 then PH.rect(o, x + 10, -462, w - 20, 5, PH.ACCENT, 1) end
    local ii = i
    PH.hit(o, 'WZMLoTab' .. i, x, -536, w, 80, function() PLN.tabTo(ii) end)
    x = x + w + 18
  end
  PH.text(o, PLN.playerName(deps), 530, -514, 400, 34, 26, PLN.TXT)
  -- 左侧：10 套配装
  PH.text(o, '配 装', -930, -426, 300, 28, 26, PH.ACCENT)
  st.grplbl = PH.text(o, PLN.groupLabel(), -620, -424, 300, 26, 18, PH.GREY)
  st.rows = {}
  for i = 1, PLN.NLO do
    local y = -360 + (i - 1) * 76
    local bg = PH.rect(o, -930, y, 420, 68, PH.PANEL, 0.95)
    local bar = PH.rect(o, -930, y, 6, 68, PH.ACCENT, 0)
    local name = PH.text(o, '', -910, y + 6, 280, 30, 26, PLN.TXT)
    local sub = PH.text(o, '', -910, y + 40, 280, 22, 17, PH.GREY)
    local icon = PLN.img(o, nil, -640, y + 9, 120, 50)
    local ii = i
    PH.hit(o, 'WZMLoRow' .. i, -930, y, 420, 68, function() PLN.select(ii) end)
    st.rows[i] = { bg = bg, bar = bar, name = name, sub = sub, icon = icon }
  end
  -- 右侧：主/副武器 + 枪械改装说明（不接原生 Gunsmith）
  st.w, st.ws, st.wi = {}, {}, {}
  for s = 1, 2 do
    local y = -360 + (s - 1) * 145
    PLN.slot(o, 'WZMLoWeapon' .. s, -470, y, 890, 130, s == 1 and '主 武 器' or '副 武 器',
      function() PLN.pkOpen('weapon', s - 1) end, s == 1 and 'w1' or 'w2')
    st.w[s] = PH.text(o, '', -450, y + 36, 560, 46, 42, PLN.TXT)
    st.ws[s] = PH.text(o, '', -450, y + 88, 560, 22, 17, PH.GREY)
    st.wi[s] = PLN.img(o, nil, 120, y + 12, 290, 106)
  end
  PH.rect(o, 440, -360, 490, 130, PH.PANEL, 0.95)
  PH.rect(o, 440, -360, 6, 130, PH.ACCENT, 1)
  PH.text(o, '枪 械 改 装', 460, -320, 450, 40, 34, PLN.TXT)
  PH.text(o, '本 版 未 接 入（保留武器基础选择）', 460, -266, 450, 24, 18, PH.GREY)
  -- 战术 / 致命 / 战地升级
  st.e, st.ei = {}, {}
  local eqs = {
    { 'WZMLoTactical', '战 术 装 备', -470, 286, 'equip', 1, 'tac' },
    { 'WZMLoLethal', '致 命 装 备', -168, 286, 'equip', 0, 'lethal' },
    { 'WZMLoField', '战 地 升 级', 134, 286, 'field', 0, 'field' },
  }
  for k, e in ipairs(eqs) do
    local xx, ww = e[3], e[4]
    PLN.slot(o, e[1], xx, -70, ww, 120, e[2], function() PLN.pkOpen(e[5], e[6]) end, e[7])
    st.ei[k] = PLN.img(o, nil, xx + 16, -28, 56, 56)
    st.e[k] = PH.text(o, '', xx + 84, -50, ww - 100, 40, 24, PLN.TXT)
  end
  -- 技能 4 格
  PH.rect(o, -470, 60, 890, 104, PH.PANEL, 0.95)
  PH.text(o, '技 能', -450, 66, 200, 22, 17, PH.GREY)
  st.p, st.pi = {}, {}
  for k = 1, 4 do
    local px0 = -466 + (k - 1) * 218
    PH.rect(o, px0, 90, 212, 66, PLN.TILE, 0.9)
    st.pi[k] = PLN.img(o, nil, px0 + 8, 103, 40, 40)
    PH.text(o, PLN.PTL[k], px0 + 56, 96, 148, 16, 14, PH.GREY)
    st.p[k] = PH.text(o, '', px0 + 56, 114, 148, 30, 20, PLN.TXT)
    local kk = k
    PH.hit(o, 'WZMLoPerk' .. k, px0, 90, 212, 66, function() PLN.pkOpen('perk', kk) end)
    PLN.rects['p' .. k] = { px0, 90, 212, 66 }
  end
  -- 连杀 3 格
  PH.rect(o, -470, 176, 890, 136, PH.PANEL, 0.95)
  PH.text(o, '连 杀 奖 励', -450, 182, 300, 22, 17, PH.GREY)
  st.k, st.ki = {}, {}
  for k = 1, 3 do
    local kx = -462 + (k - 1) * 294
    PH.rect(o, kx, 208, 286, 100, PLN.TILE, 0.9)
    st.ki[k] = PLN.img(o, nil, kx + 10, 244, 44, 44)
    st.k[k] = PH.text(o, '', kx + 62, 238, 214, 40, 22, PLN.TXT)
    local kk = k
    PH.hit(o, 'WZMLoStreak' .. k, kx, 208, 286, 100, function() PLN.pkOpen('streak', kk) end)
    PLN.rects['s' .. k] = { kx, 208, 286, 100 }
  end
  st.kx = PH.text(o, '', -450, 284, 860, 20, 16, PH.GREY)
  -- 操作提示
  PH.rect(o, -470, 322, 890, 76, 0x000000, 0.35)
  PH.text(o, '点左侧配装切换；点武器 / 战术 / 致命 / 战地升级 / 技能 / 连杀打开选择页。', -450, 330, 860, 24, 17, PH.HILITE)
  PH.text(o, '选择页里点卡片即装备，返回取消。手柄：L / R 移动焦点，A 打开，B 返回。', -450, 356, 860, 24, 16, PH.GREY)
  st.msg = PH.text(o, '', -930, 402, 1860, 26, 20, PH.ACCENT)
  -- 底部
  PH.rect(o, -1200, 488, 2400, 52, 0x0B0A0A, 0.9)
  PH.text(o, '点 击 选 择        B / 返 回 退 出', -660, 500, 1600, 28, 20, 0xDDDDDD, LUI.Alignment.Center)
  PH.rect(o, 820, 496, 110, 40, PH.PANEL, 0.95)
  PH.text(o, '返 回', 820, 504, 110, 26, 20, PLN.TXT, LUI.Alignment.Center)
  PH.hit(o, 'WZMLoBack', 820, 496, 110, 40, function() PLN.close(PLN.cur and PLN.cur.menu) end)
  -- 焦点框（手柄）
  st.focusBars = {}
  for i = 1, 4 do st.focusBars[i] = PH.rect(o, 0, 0, 0, 0, PH.ACCENT, 0) end
  st.slotRects = PLN.rects or {}
  PLN.rects = nil
  st.root = o
  menu:addElement(o)
  PLN.cur = st
  st.hubRoot = PLN.hideHub(menu)
  PLN.focusTo('w1')
  PLN.refresh(true)
  if type(LOADOUT) ~= 'table' or type(LOADOUT.GetLoadoutPlayerData) ~= 'function' then
    PLN.say('引擎缺少 LOADOUT API：本页只能显示空数据')
  end
  return true
end

function PLN.select(i)
  i = math.floor(tonumber(i) or 1)
  if i < 1 then i = 1 elseif i > PLN.NLO then i = PLN.NLO end
  if i == PLN.loCur then PLN.refresh(true) return end
  PLN.loCur = i
  PLN.pmLast = nil
  PLN.perkSync()
  PLN.refresh(true)
end

function PLN.clearDetail(st)
  for s = 1, 2 do
    PLN.setT(st.w[s], '')
    PLN.setT(st.ws[s], '')
    PLN.setImg(st.wi[s], nil)
  end
  for k = 1, 3 do PLN.setT(st.e[k], '') end
  for k = 1, 4 do PLN.setT(st.p[k], '') end
  for k = 1, 3 do PLN.setT(st.k[k], '') end
end

function PLN.refresh(force, grp0)
  local st = PLN.cur
  if not st then return end
  local grp = grp0 or PLN.statsGroup()
  if st.group ~= grp then
    st.group = grp
    PLN.loCur = 1
    PLN.pmLast = nil
    PLN.setT(st.grplbl, PLN.groupLabel(grp))
    PLN.say(grp == 6 and '当前为大逃杀配装' or '当前为多人对战配装')
    force = true
  end
  local cur = PLN.loCur or 1
  if cur < 1 then cur = 1 elseif cur > PLN.NLO then cur = PLN.NLO end
  PLN.loCur = cur
  local setT, setA, setC, setImg = PLN.setT, PLN.setA, PLN.setC, PLN.setImg
  local curLo, curW0, curW1, curImg0
  for i = 1, PLN.NLO do
    local lo = PLN.loData(i)
    local r = st.rows[i]
    setT(r.name, PLN.nameOf(lo, i))
    local w0 = lo and PLN.wName(lo, 0) or nil
    local w1 = lo and PLN.wName(lo, 1) or nil
    if r.s0 ~= w0 or r.s1 ~= w1 then
      r.s0, r.s1 = w0, w1
      setT(r.sub, lo and (w0 .. '  |  ' .. w1) or '')
    end
    setA(r.bar, i == cur and 1 or 0)
    setC(r.bg, i == cur and PLN.TILE or PH.PANEL)
    local im = lo and PLN.wImg(lo, 0) or nil
    setImg(r.icon, im)
    if i == cur then curLo, curW0, curW1, curImg0 = lo, w0, w1, im end
  end
  local lo = curLo
  if not lo then
    PLN.clearDetail(st)
    return
  end
  -- 当前配装的武器名/图已在上面的行循环里取过，直接复用，少两次引擎查表。
  setT(st.w[1], curW0)
  setT(st.ws[1], PLN.wClass(lo, 0))
  setImg(st.wi[1], curImg0)
  setT(st.w[2], curW1)
  setT(st.ws[2], PLN.wClass(lo, 1))
  setImg(st.wi[2], PLN.wImg(lo, 1))
  local n, img = PLN.eqInfo(PLN.eqRef(lo, 1))
  setT(st.e[1], n)
  setImg(st.ei[1], img)
  n, img = PLN.eqInfo(PLN.eqRef(lo, 0))
  setT(st.e[2], n)
  setImg(st.ei[2], img)
  local fr = PLN.fieldRef(lo)
  setT(st.e[3], PLN.superInfo(fr))
  setImg(st.ei[3], PLN.none(fr) and nil or PLN.get(PLN._superImage, fr))
  local pp = PLN.loPerks(lo) or {}
  for k = 1, 4 do
    local pn, pi = PLN.perkInfo(pp[k])
    setT(st.p[k], pn)
    setImg(st.pi[k], pi)
  end
  if grp == 6 then
    for k = 1, 3 do setT(st.k[k], '') setImg(st.ki[k], nil) end
    setT(st.kx, '大 逃 杀 不 使 用 连 杀 奖 励')
  else
    setT(st.kx, '')
    for k = 1, 3 do
      local ref = PLN.get(PLN._streakRef, k, grp)
      local sn, si = PLN.streakInfo(ref)
      setT(st.k[k], sn)
      setImg(st.ki[k], si)
    end
  end
end

function PLN.streakNode(k, grp)
  return PLAYER_DATA.IO(0, grp or PLN.statsGroup()).squadMembers.killstreakSetups[k - 1].killstreak
end

function PLN._streakRef(k, grp)
  return PLN.streakNode(k, grp):get()
end

-- ---------------------------------------------------------------- 焦点（手柄）
function PLN.focusTo(id)
  local st = PLN.cur
  if not st then return end
  local r = st.slotRects and st.slotRects[id]
  if not r then return end
  st.focus = id
  local x, y, w, h = r[1], r[2], r[3], r[4]
  PLN.setBar(st.focusBars[1], x - 4, y - 4, w + 8, 4)
  PLN.setBar(st.focusBars[2], x - 4, y + h, w + 8, 4)
  PLN.setBar(st.focusBars[3], x - 4, y, 4, h)
  PLN.setBar(st.focusBars[4], x + w, y, 4, h)
  for i = 1, 4 do PLN.setA(st.focusBars[i], 1) end
end

function PLN.focusMove(d)
  local st = PLN.cur
  if not st then return end
  local idx = 1
  for i, id in ipairs(PLN.SLOTS) do if id == st.focus then idx = i end end
  idx = idx + d
  if idx < 1 then idx = #PLN.SLOTS elseif idx > #PLN.SLOTS then idx = 1 end
  PLN.focusTo(PLN.SLOTS[idx])
end

function PLN.openFocused()
  local st = PLN.cur
  if not st then return end
  local id = st.focus
  if id == 'w1' then return PLN.pkOpen('weapon', 0) end
  if id == 'w2' then return PLN.pkOpen('weapon', 1) end
  if id == 'tac' then return PLN.pkOpen('equip', 1) end
  if id == 'lethal' then return PLN.pkOpen('equip', 0) end
  if id == 'field' then return PLN.pkOpen('field', 0) end
  local c = id and id:sub(1, 1)
  local n = tonumber(id and id:sub(2))
  if c == 'p' and n then return PLN.pkOpen('perk', n) end
  if c == 's' and n then return PLN.pkOpen('streak', n) end
end

-- ---------------------------------------------------------------- 选择器
function PLN.pkOpen(kind, slot)
  local st = PLN.cur
  if not st or not st.root then return false end
  if kind == 'streak' and PLN.isBR() then PLN.say('大逃杀不使用连杀奖励') return false end
  if not PLN.loData(PLN.loCur or 1) then PLN.say('没有配装数据（LOADOUT API 未就绪）') return false end
  PLN.pk = { kind = kind, slot = tonumber(slot) or 0, tab = 1, top = 0, idx = 1 }
  PLN.pkBuild()
  return true
end

function PLN.pkClose(silent)
  local o = PLN.pkRoot
  PLN.pkRoot = nil
  PLN.pk = nil
  PLN.pkCells = nil
  PLN.pkList = nil
  PLN.pkTabs = nil
  PLN.pkCur = nil
  if o then pcall(o.RemoveFromParent, o) end
  if not silent and PLN.cur and PLN.cur.root then PLN.setA(PLN.cur.root, 1) end
end

function PLN.pkDataSet()
  local st = PLN.cur
  if not st or not PLN.pk then return nil end
  local lo = PLN.loData(PLN.loCur or 1)
  if not lo then return nil end
  local kind = PLN.pk.kind
  if kind == 'weapon' then
    local tabs = PLN.wTabs()
    PLN.pk.tab = math.max(1, math.min(PLN.pk.tab or 1, #tabs))
    local cls = tabs[PLN.pk.tab][1]
    local list = PLN.wFilter(cls)
    local cur = PLN.wRef(lo, PLN.pk.slot)
    return list, tabs, cur, PLN.pk.slot == 0 and '主 武 器' or '副 武 器'
  elseif kind == 'equip' then
    return PLN.eqList(PLN.pk.slot), nil, PLN.eqRef(lo, PLN.pk.slot),
      PLN.pk.slot == 0 and '致 命 装 备' or '战 术 装 备'
  elseif kind == 'field' then
    return PLN.fuList(), nil, PLN.fieldRef(lo), '战 地 升 级'
  elseif kind == 'perk' then
    local k = PLN.pk.slot
    local want = (k <= 2 and 1) or (k == 3 and 2) or 3
    local cur = PLN.loPerks(lo) or {}
    local used = {}
    for j = 1, 4 do if j ~= k and cur[j] then used[cur[j]] = true end end
    local list = {}
    for _, p in ipairs(PLN.perkAll()) do
      if p.ty == want and not used[p.ref] then list[#list + 1] = p end
    end
    return list, nil, cur[k], PLN.PTL[k]
  elseif kind == 'streak' then
    local k = PLN.pk.slot
    return PLN.streakList(), nil, PLN.get(PLN._streakRef, k), '连 杀 奖 励 ' .. k
  end
  return nil
end

function PLN.pkBuild()
  local st = PLN.cur
  if not st or not PLN.pk then return end
  local list, tabs, cur, title = PLN.pkDataSet()
  if not list then PLN.say('没有配装数据（LOADOUT API 未就绪）') return end
  PLN.pkList = list
  PLN.pkTabs = tabs
  PLN.pkCur = cur
  local n = #list
  local pageSize = 20
  PLN.pk.idx = math.max(1, math.min(PLN.pk.idx or 1, math.max(n, 1)))
  local maxTop = math.max(0, math.ceil(n / pageSize) - 1)
  local page = math.floor((PLN.pk.idx - 1) / pageSize)
  local top = PLN.pk.top or 0
  if page < top then top = page
  elseif page > top + 3 then top = page - 3 end
  PLN.pk.top = top
  PLN.pk.top = math.max(0, math.min(PLN.pk.top or 0, maxTop))
  local old = PLN.pkRoot
  PLN.pkRoot = nil
  if old then pcall(old.RemoveFromParent, old) end
  local o = fullscreen()
  o.id = 'WZMPicker'
  o:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  PH.rect(o, -1200, -540, 2400, 1080, 0x000000, 0.94)
  PLN.block(o, 'WZMPkBlock')
  PH.rect(o, -1200, -540, 2400, 86, 0x0B0A0A, 0.95)
  PH.rect(o, -1200, -456, 2400, 4, PH.ACCENT, 1)
  PH.text(o, '配 装  /  ' .. PLN.nameOf(PLN.loData(PLN.loCur or 1), PLN.loCur or 1), -930, -515, 1200, 36, 28, PH.ACCENT)
  PH.text(o, title or '', -930, -440, 1200, 50, 44, PLN.TXT)
  if PLN.pk.kind == 'weapon' and tabs then
    local tx = -930
    for i, t in ipairs(tabs) do
      local w = 150
      PH.text(o, t[2], tx, -384, w, 28, 20, i == PLN.pk.tab and PLN.TXT or PH.GREY, LUI.Alignment.Center)
      if i == PLN.pk.tab then PH.rect(o, tx + 20, -350, w - 40, 4, PH.ACCENT, 1) end
      local ii = i
      PH.hit(o, 'WZMPkTab' .. i, tx, -392, w, 44, function()
        if PLN.pk and PLN.pk.tab ~= ii then
          PLN.pk.tab = ii
          PLN.pk.idx = 1
          PLN.pk.top = 0
          PLN.pkBuild()
        end
      end)
      tx = tx + w + 8
    end
  end
  local GX, GY, CW, CH, GAP = -930, -310, 346, 150, 12
  -- 翻页/换页签复用 cell 记录表，只重置内容；避免每页新建一批小 table 给 GC。
  local cells = PLN.pkCells
  if not cells then cells = {} PLN.pkCells = cells end
  local nc = 0
  for k = 1, pageSize do
    local i = (PLN.pk.top or 0) * pageSize + k
    local it = list[i]
    if it then
      local c = (k - 1) % 5
      local r = math.floor((k - 1) / 5)
      local x = GX + c * (CW + GAP)
      local y = GY + r * (CH + GAP)
      local eq = (it.ref == PLN.pkCur)
      local border = PH.rect(o, x - 3, y - 3, CW + 6, CH + 6, eq and PH.ACCENT or PLN.LINE, 1)
      PH.rect(o, x, y, CW, CH, PH.PANEL, 1)
      if it.img then
        if it.wide then PLN.img(o, it.img, x + 40, y + 10, CW - 80, 70)
        else PLN.img(o, it.img, x + (CW - 64) / 2, y + 10, 64, 64) end
      end
      PH.text(o, it.name or '', x + 10, y + 84, CW - 20, 26, 20, PLN.TXT)
      if it.sub then PH.text(o, it.sub, x + 10, y + 112, CW - 20, 20, 16, PH.GREY) end
      if eq then
        PH.rect(o, x, y, CW, 24, PH.ACCENT, 1)
        PH.text(o, '已 装 备', x, y + 3, CW, 20, 15, PH.DARK, LUI.Alignment.Center)
      end
      local ii = i
      PH.hit(o, 'WZMPkCell' .. k, x, y, CW, CH, function() PLN.pkEquipAt(ii) end)
      nc = nc + 1
      local cell = cells[nc]
      if cell then cell.border = border; cell.idx = i; cell.ref = it.ref
      else cells[nc] = { border = border, idx = i, ref = it.ref } end
    end
  end
  for z = #cells, nc + 1, -1 do cells[z] = nil end
  local first = (PLN.pk.top or 0) * pageSize + 1
  local last = math.min(n, ((PLN.pk.top or 0) + 1) * pageSize)
  PLN.pkInfo = PH.text(o,
    n > 0 and (first .. ' - ' .. last .. '  /  ' .. n) or '没有可选项目',
    -930, 348, 600, 24, 18, PH.GREY)
  PH.rect(o, 700, 340, 100, 40, PH.PANEL, 0.95)
  PH.text(o, '上 页', 700, 348, 100, 24, 18, PLN.TXT, LUI.Alignment.Center)
  PH.hit(o, 'WZMPkUp', 700, 340, 100, 40, function() PLN.pkPage(-1) end)
  PH.rect(o, 810, 340, 100, 40, PH.PANEL, 0.95)
  PH.text(o, '下 页', 810, 348, 100, 24, 18, PLN.TXT, LUI.Alignment.Center)
  PH.hit(o, 'WZMPkDown', 810, 340, 100, 40, function() PLN.pkPage(1) end)
  PH.rect(o, -1200, 488, 2400, 52, 0x0B0A0A, 0.9)
  PH.text(o, '点 卡 片 装 备        B / 返 回 取 消', -660, 500, 1600, 28, 20, 0xDDDDDD, LUI.Alignment.Center)
  PH.rect(o, -930, 496, 160, 40, PH.PANEL, 0.95)
  PH.text(o, '返 回', -930, 504, 160, 26, 20, PLN.TXT, LUI.Alignment.Center)
  PH.hit(o, 'WZMPkBack', -930, 496, 160, 40, function() PLN.pkClose() end)
  PLN.pkRoot = o
  st.menu:addElement(o)
  if st.root then PLN.setA(st.root, 0) end
  PLN.pkFocus()
end

function PLN.pkFocus()
  if not PLN.pk or not PLN.pkCells then return end
  for _, c in ipairs(PLN.pkCells) do
    local foc = (c.idx == PLN.pk.idx)
    local eq = (c.ref ~= nil and c.ref == PLN.pkCur)
    PLN.setC(c.border, foc and 0xFFFFFF or (eq and PH.ACCENT or PLN.LINE))
  end
end

function PLN.pkMove(d)
  if not PLN.pk or not PLN.pkList then return end
  local n = #PLN.pkList
  if n == 0 then return end
  local i = (PLN.pk.idx or 1) + d
  if i < 1 then i = 1 elseif i > n then i = n end
  if i == PLN.pk.idx then return end
  PLN.pk.idx = i
  local page = math.floor((i - 1) / 20)
  if page ~= (PLN.pk.top or 0) then PLN.pk.top = page; PLN.pkBuild() else PLN.pkFocus() end
end

function PLN.pkTab(d)
  if not PLN.pk or PLN.pk.kind ~= 'weapon' or not PLN.pkTabs then return end
  local t = (PLN.pk.tab or 1) + d
  if t < 1 then t = #PLN.pkTabs elseif t > #PLN.pkTabs then t = 1 end
  PLN.pk.tab = t
  PLN.pk.idx = 1
  PLN.pk.top = 0
  PLN.pkBuild()
end

function PLN.pkPage(d)
  if not PLN.pk or not PLN.pkList then return end
  local n = #PLN.pkList
  local maxTop = math.max(0, math.ceil(n / 20) - 1)
  local t = (PLN.pk.top or 0) + d
  if t < 0 then t = 0 elseif t > maxTop then t = maxTop end
  if t ~= PLN.pk.top then
    PLN.pk.top = t
    PLN.pk.idx = t * 20 + 1
    PLN.pkBuild()
  end
end

-- 写回：只用游戏自己的接口 / 玩家数据节点，不做整棵树镜像。
function PLN.apply(it)
  local lo = PLN.loData(PLN.loCur or 1)
  if not lo then error('没有配装数据') end
  local kind = PLN.pk.kind
  local slot = PLN.pk.slot
  if kind == 'weapon' then
    WEAPON.EquipBaseWeapon(lo.weaponSetups[slot], it.ref)
  elseif kind == 'equip' then
    EQUIPMENT.SetEquippedEquipment(0, (PLN.loCur or 1) - 1, slot, it.ref)
    if PLN.eqRef(lo, slot) ~= it.ref then
      lo.equipmentSetups[slot].equipment:set(it.ref)
    end
  elseif kind == 'field' then
    lo.fieldUpgrades[0]:set(it.ref)
  elseif kind == 'perk' then
    PLN.perkSet(lo, slot, it.ref)
  elseif kind == 'streak' then
    local grp = PLN.statsGroup()
    local mine = PLN.get(PLN._streakRef, slot, grp)
    for j = 1, 3 do
      if j ~= slot and PLN.get(PLN._streakRef, j, grp) == it.ref then
        PLN.streakNode(j, grp):set(mine or 'none')
      end
    end
    PLN.streakNode(slot, grp):set(it.ref)
  end
end

function PLN.pkEquipAt(i)
  if not PLN.pk or not PLN.pkList then return end
  local it = PLN.pkList[i]
  if not it then return end
  local ok, err = pcall(PLN.apply, it)
  if not ok then PLN.say('装备失败：' .. tostring(err)) return end
  PLN.pkClose()
  PLN.pmLast = nil
  PLN.perkSync()
  PLN.refresh(true)
  PLN.say('已装备 ' .. tostring(it.name or it.ref))
end

function PLN.pkEvent(k)
  if not PLN.pkRoot then return false end
  if k == 'w' then k = 'U' elseif k == 'W' then k = 'D' end
  if k == 'B' then PLN.pkClose() return true end
  if k == 'A' then PLN.pkEquipAt(PLN.pk and PLN.pk.idx or 1) return true end
  if k == 'L' or k == 'R' or k == 'l' or k == 'r' then
    PLN.pkTab((k == 'L' or k == 'l') and -1 or 1)
    return true
  end
  if k == '<' or k == '>' then PLN.pkMove(k == '<' and -1 or 1) return true end
  if k == 'U' then PLN.pkMove(-5) return true end
  if k == 'D' then PLN.pkMove(5) return true end
  return false
end

-- ---------------------------------------------------------------- 生命周期
function PLN.drop()
  PLN.cur = nil
  PLN.pkRoot = nil
  PLN.pk = nil
  PLN.pkCells = nil
  PLN.pkList = nil
  PLN.pkTabs = nil
  PLN.pkCur = nil
  PLN.pmLast = nil
end

function PLN.close(menu)
  local st = PLN.cur
  if not st then return false end
  if menu ~= nil and st.menu ~= menu then PLN.drop() return false end
  PLN.pkClose(true)
  local o = st.root
  PLN.cur = nil
  PLN.pmLast = nil
  if o then pcall(o.RemoveFromParent, o) end
  PLN.showHub(st.menu, st.hubRoot)
  return true
end

function PLN.tick(menu)
  local st = PLN.cur
  if not st or not st.root then return false end
  if menu ~= nil and st.menu ~= menu then PLN.drop() return false end
  PLN.ticks = PLN.ticks + 1
  -- hub 可能在我们开着页时被引擎重建：新根也要藏起来，否则会从页面下面露出来。
  -- deep2 证实 LUI 每帧按 element draw list 遍历（mw2-ui-deep §4.3），重复 SetAlpha 不改变
  -- 绘制成本、还会多一次引擎边界调用；只在根换新时藏即可（同一根 alpha 只有本页会改）。
  local ph = PH and PH.cur or nil
  if ph and ph.menu == st.menu and ph.root and st.hubRoot ~= ph.root then
    st.hubRoot = ph.root
    pcall(ph.root.SetAlpha, ph.root, 0)
  end
  local grp
  if PLN.ticks % 10 == 1 then
    local ok, par = pcall(st.root.getParent, st.root)
    if ok and par == nil then
      PLN.drop()
      return false
    end
    if not PLN.pkRoot then
      grp = PLN.statsGroup()
      PLN.refresh(false, grp)
    end
  end
  PLN.perkSync(grp)
  PLN.msgTick()
  return true
end

function PLN.eventInner(k)
  if PLN.pkRoot then return PLN.pkEvent(k) end
  local st = PLN.cur
  if not st then return false end
  if k == 'w' then k = 'U' elseif k == 'W' then k = 'D' end
  if k == 'B' or k == 'S' then PLN.close(st.menu) return true end
  if k == 'A' then PLN.openFocused() return true end
  if k == 'U' or k == 'D' then PLN.select((PLN.loCur or 1) + (k == 'U' and -1 or 1)) return true end
  if k == 'L' or k == 'R' or k == '<' or k == '>' then
    PLN.focusMove((k == 'L' or k == '<') and -1 or 1)
    return true
  end
  return false
end

-- 手柄入口：由 lead 的导航层调用（不注册全局按键钩子，不抢 LUI 事件）。
function PLN.event(k)
  if type(k) ~= 'string' then return false end
  local ok, res = pcall(PLN.eventInner, k)
  if not ok then
    rawset(_G, 'ProjectWZMPageError', 'pcloadout:event:' .. tostring(res))
    return false
  end
  return res
end

-- ============================================================================
-- 导出（M 是本 chunk 的模块表；PH.loadoutsEvent 给手柄/导航层用同一入口）
-- ============================================================================
M.buildLoadouts = PLN.build
M.buildLoadoutsPC = PLN.build
M.pcLoadoutsOpen = PLN.build
M.pcLoadoutsClose = PLN.close
M.pcLoadoutsTick = PLN.tick
M.pcLoadoutsIsOpen = function() return PLN.cur ~= nil end
M.pcLoadoutsEvent = PLN.event
M.pcLoadoutsPerkSync = PLN.perkSync
PH.loadoutsEvent = PLN.event

-- 自注册到 Lab.tick（返回值必须 nil，否则 due() 会把它当泵的待交回结果并停掉后面的任务）。
function PLN.pumpTick()
  local ok, err = pcall(PLN.tick, nil)
  if not ok then
    rawset(_G, 'ProjectWZMPageError', 'pcloadout-tick:' .. tostring(err))
    pcall(PLN.close, nil)
  end
  return nil
end
do
  local Lab = rawget(_G, 'Lab')
  if type(Lab) == 'table' and type(Lab.tick) == 'table' and type(Lab.tick.add) == 'function' then
    pcall(Lab.tick.add, 'pcloadout', PLN.pumpTick)
  end
end

-- ==================== part_pcbarracks.lua ====================
-- ============================================================================
-- part_pcbarracks.lua —— PC 版 BARRACKS 页（玩家卡 / 名片・徽章选择器 / 战绩区）
-- ----------------------------------------------------------------------------
-- 来源：unpacked/reference/foreign-202612171155/gfx.lua（证据：static，逐行对照）
--   cardImg / emblemImg / fmtTime / ratio      5219-5233
--   G.bkClose                                  5234
--   G.bkOpen                                   5235-5283  整页布局 + 原生选择器调用
--   tabBar                                     4002-4015  本页是第 4 个页签
--   G.statTick                                 5286-5354  **未搬**（见下）
--
-- 统计：上游 statTick 在局内读计分板（GameX.GetPlayerScoreInfoAtRankForGameMode）并累加进
-- cfg.stat_*（settings 写回：G.pending 'set:stat_*'）。本包没有这套 settings 白名单/写回，
-- 所以这里**不编数字**：只有调用方通过 deps.stats() 或 lab.stat_* 给出真实值时按上游 12 格
-- 渲染；没有就整块标「未统计」。缺口与补法见 work/subagents/pcbarracks-port/REPORT.md。
--
-- 只新增 1 个 chunk 级 local（PB），其余挂 PB / PH / M。必须拼在 part_pchub.lua 之后
-- （PB.ph() 用 PH 的绘制 helper），坐标同 part_pcops/part_pcloadout：px()，不加 YOFF/TS。
-- ============================================================================
local PB = {
  cur = nil,            -- 当前页状态（menu / deps / root / items / cardIdx / emblemIdx / focusId）
  ticks = 0,
  log = {},             -- 最近 40 条（没有上游 G.log；同时留一份在 _G）
  ACCENT = C_ON, DARK = C_TXT_ON, PANEL = C_PANEL, GREY = C_DIM,
  SUB = 0x404040, WHITE = 0xF2F2F2, TILE = 0x282828,
  STATK = { 'matches', 'wins', 'losses', 'kills', 'deaths', 'assists', 'score', 'time', 'best' },
  STATLAB = { 'stat_matches', 'stat_wins', 'stat_losses', 'stat_kills', 'stat_deaths',
              'stat_assists', 'stat_score', 'stat_time', 'stat_best' },
  -- 上游直接 RequestAddMenu 的菜单类型名（gfx:5260-5261）。名字照抄，不自己发明；
  -- 3.10 里是否存在由 pcall + ProjectWZMPageError 暴露（见 REPORT 的待确认项）。
  PICKER = { card = 'MobilePlayerCardSelectMenu', emblem = 'MobileEmblemSelectMenu' },
  dsCard = nil, dsEmblem = nil,   -- LUI.DataSourceInControllerModel 对象缓存（上游 G.cardDS/G.emblemDS）
}

-- ---------------------------------------------------------------- 基础 helper
-- PH 是 part_pchub.lua 的 chunk 级 local：本文件排错位置（PH 变成 nil 全局）时明确失败，
-- 不半画一棵树。
function PB.ph()
  local ph = PH
  if type(ph) == 'table' and type(ph.rect) == 'function' and type(ph.text) == 'function' then return ph end
  return nil
end

-- 每拍都会走到的 pcall：命名 helper + pcall(fn, args) 不再每次新建闭包
-- （reverse/engine/deep2/cpu-perf-deep.md §3.3：UI VM 的 C pcall 每秒上千次）。
function PB._dsNew(model) return LUI.DataSourceInControllerModel.new(model) end
function PB._dsValue(ds) return ds:GetValue(0) end
function PB._parent(e) return e:getParent() end
function PB._remove(e) e:RemoveFromParent() end
function PB._onStack(menu)
  local fm = LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
  if type(fm) ~= 'table' then return false end
  local stack = fm.menuInfoStack
  if stack then
    for _, m in ipairs(stack) do
      if m.menu == menu then return true end
    end
  end
  return false
end
function PB._swallow() return true end

-- 老外 I()：材质名可能不存在（离线档案），失败就整块透明，不留白框。
function PB.img(p, mat, x, y, w, h)
  local e = LUI.UIImage.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  local ok = type(mat) == 'string' and mat ~= ''
  if ok then ok = pcall(function() e:setImage(RegisterMaterial(mat)) end) end
  if not ok then pcall(e.SetAlpha, e, 0) end
  p:addElement(e)
  return e
end

-- 点击区：登记到本页的焦点表，再交给 PH.hit（它负责 pcall + 手柄钩子）。
function PB.hit(p, id, x, y, w, h, fn)
  local st = PB.cur
  if st and st.root == p then
    st.items[#st.items + 1] = { id = id, x = x, y = y, w = w, h = h, action = fn }
  end
  local ph = PB.ph()
  if not ph then return nil end
  return ph.hit(p, id, x, y, w, h, fn)
end

-- 手柄焦点框（上游 navRing，gfx:512-521）：四块 4px 黄条围住当前项。
function PB.ring()
  local st = PB.cur
  if not st or not st.root then return end
  local ph = PB.ph()
  if not ph then return end
  local it
  local items = st.items
  if items then
    for _, x in ipairs(items) do if x.id == st.focusId then it = x end end
  end
  if not it then return end
  if st.ringEl then pcall(PB._remove, st.ringEl) end
  local r = LUI.UIElement.new()
  r:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  local t = 4
  local x, y, w, h = it.x - t, it.y - t, it.w + 2 * t, it.h + 2 * t
  ph.rect(r, x, y, w, t, PB.ACCENT, 1)
  ph.rect(r, x, y + h - t, w, t, PB.ACCENT, 1)
  ph.rect(r, x, y, t, h, PB.ACCENT, 1)
  ph.rect(r, x + w - t, y, t, h, PB.ACCENT, 1)
  st.root:addElement(r)
  st.ringEl = r
end

function PB.focus(id)
  local st = PB.cur
  if not st or st.focusId == id then return end
  st.focusId = id
  PB.ring()
end

-- 焦点顺序：名片 → 徽章 → 返回（上游 navFocus.bk 默认 'WZMBkCard'）。
PB.FOCUS = { 'WZMBkCard', 'WZMBkEmblem', 'WZMBack' }
function PB.focusMove(d)
  local st = PB.cur
  if not st then return end
  local n = #PB.FOCUS
  local i = 1
  for k, v in ipairs(PB.FOCUS) do if v == st.focusId then i = k end end
  i = math.max(1, math.min(n, i + d))
  PB.focus(PB.FOCUS[i])
end

function PB.logAdd(s)
  s = tostring(s)
  PB.log[#PB.log + 1] = s
  if #PB.log > 40 then table.remove(PB.log, 1) end
  rawset(_G, 'ProjectWZMPcBarracksLog', table.concat(PB.log, '\n'))
  local L = rawget(_G, 'Lab')
  if type(L) == 'table' and type(L.log) == 'function' then pcall(L.log, 'pcbarracks', s) end
end

-- ---------------------------------------------------------------- 数据（只读引擎 / lab）
-- 老外 cardImg / emblemImg（gfx:5219-5231）：索引来自 lab，图像来自引擎的两个 Utils 表。
-- 表不存在（3.10 换成别的名字、或离线档案没加载）时返回 nil —— 不伪造材质名。
function PB.cardIdx()
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  local v = type(lab) == 'table' and tonumber(lab.callingCard) or nil
  if not v then v = PB.dsIndex('card') end
  return v
end

function PB.emblemIdx()
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  local v = type(lab) == 'table' and tonumber(lab.emblem) or nil
  if not v then v = PB.dsIndex('emblem') end
  return v
end

-- 上游 6457-6470：菜单显示的是 controller model 的 social.playerCard.*Index（在线才填），
-- 他们每拍把 lab 的值写进 data source；我们只反过来读（引擎有的数据不镜像写回，PITFALLS #5）。
function PB.dsIndex(which)
  local key = (which == 'card') and 'dsCard' or 'dsEmblem'
  local model = (which == 'card') and 'social.playerCard.backgroundIndex'
                              or 'social.playerCard.emblemIndex'
  local ds = PB[key]
  if not ds then
    local ok, v = pcall(PB._dsNew, model)
    if not ok then PB[key] = nil return nil end
    ds = v
    PB[key] = ds
  end
  local ok, v = pcall(PB._dsValue, ds)
  if ok then return tonumber(v) end
  PB[key] = nil
  return nil
end

function PB.cardImg(idx)
  idx = tonumber(idx)
  if not idx or idx <= 0 then return nil end
  local C = rawget(_G, 'CallingCardUtils')
  if type(C) ~= 'table' or type(C.FindPlayerCardGivenIndex) ~= 'function' then return nil end
  local ok, c = pcall(C.FindPlayerCardGivenIndex, idx)
  if not ok or type(c) ~= 'table' then return nil end
  local m = c.assetRef or c.ref
  if type(m) ~= 'string' or m == '' or m == 'none' then return nil end
  return m
end

function PB.emblemImg(idx)
  idx = tonumber(idx)
  if not idx or idx <= 0 then return nil end
  local E = rawget(_G, 'EmblemEditorUtils')
  if type(E) ~= 'table' or type(E.GetEmblemImageFromID) ~= 'function' then return nil end
  local ok, m = pcall(E.GetEmblemImageFromID, idx)
  if not ok or type(m) ~= 'string' or m == '' or m == 'ui_shared_transparent' then return nil end
  return m
end

-- 老外 fmtTime / ratio（gfx:5232-5233）：逐行照搬，只在真有统计时用。
function PB.fmtTime(s)
  s = math.floor(tonumber(s) or 0)
  local h = math.floor(s / 3600)
  local m = math.floor((s % 3600) / 60)
  if h > 0 then return h .. 'H ' .. m .. 'M' end
  return m .. 'M'
end

function PB.ratio(a, b)
  a = tonumber(a) or 0
  b = tonumber(b) or 0
  if b <= 0 then return string.format('%.2f', a) end
  return string.format('%.2f', a / b)
end

-- 战绩数据：只有「调用方给的真值」才渲染。deps.stats() 优先，其次 lab.stat_*。
-- 都不存在 -> nil -> 战绩区显示「未统计」（上游 statTick 未搬，见文件头）。
function PB.stats()
  local st = PB.cur
  local d = st and st.deps or nil
  if type(d) == 'table' and type(d.stats) == 'function' then
    local ok, v = pcall(d.stats)
    if ok and type(v) == 'table' then
      local keys = PB.STATK
      for i = 1, #keys do
        local n = tonumber(v[keys[i]])
        if n and n ~= 0 then return v end
      end
    end
  end
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  if type(lab) == 'table' then
    local out = PB._statBuf
    if not out then out = {} PB._statBuf = out end
    local keys, labs = PB.STATK, PB.STATLAB
    local any = false
    for i = 1, #keys do
      local n = tonumber(lab[labs[i]])
      out[keys[i]] = n or 0
      if n and n ~= 0 then any = true end
    end
    if any then return out end
  end
  return nil
end

function PB.statSig(s)
  if s == nil then s = PB.stats() end
  if not s then return 'none' end
  local t = PB._sigBuf
  if not t then t = {} PB._sigBuf = t end
  local keys = PB.STATK
  for i = 1, #keys do t[i] = math.floor(tonumber(s[keys[i]]) or 0) end
  return table.concat(t, ',', 1, #keys)
end

-- tick 的统计比较只读 build 时缓存的数值；命中时不再新建数组和拼接字符串。
function PB.statChanged(s)
  local st = PB.cur
  local old = st and st.statVals
  if not s then return old ~= nil end
  if not old then return true end
  local keys = PB.STATK
  for i = 1, #keys do
    if old[i] ~= math.floor(tonumber(s[keys[i]]) or 0) then return true end
  end
  return false
end

function PB.name(st)
  local d = st and st.deps or nil
  local nm
  if type(d) == 'table' and type(d.name) == 'function' then
    local ok, v = pcall(d.name)
    if ok and type(v) == 'string' then nm = v end
  end
  if nm == nil or nm == '' then
    -- 上游 5250：没有启动器名字时用游戏自己的名字（Android 是 androidUser(...)）
    pcall(function()
      local g = tostring(Lobby.GetLocalPlayerDataSource(0).gamertag:GetValue(0) or '')
      if not g:find('xhash', 1, true) and g:sub(1, 1) ~= '@' then nm = g:gsub('%(.*$', '') end
    end)
  end
  if (nm == nil or nm == '') then
    local ph = PB.ph()
    if ph then nm = ph.name(st) end
  end
  if nm == nil or nm == '' then nm = '玩家' end
  return string.upper(tostring(nm))
end

-- 上游 5253：PROGRESSION.GetPlayerDisplayLevel(0)；读不到就不写数字（不假造等级）。
function PB.level()
  local v
  pcall(function()
    local P = rawget(_G, 'PROGRESSION')
    if type(P) == 'table' and type(P.GetPlayerDisplayLevel) == 'function' then
      v = tonumber(P.GetPlayerDisplayLevel(0))
    end
  end)
  if not v or v < 1 then return nil end
  return v
end

-- ---------------------------------------------------------------- 原生选择器
-- 上游 5260-5261：直接 RequestAddMenu 游戏自己的名片/徽章菜单，我们不重画选择器。
-- 打不开就把错误留在 ProjectWZMPageError + 底部提示，不做假动作。
function PB.openPicker(which)
  local st = PB.cur
  if not st then return false end
  local name = PB.PICKER[which]
  if not name then return false end
  local ok, err = pcall(LUI.FlowManager.RequestAddMenu, name, true, 0, false, {})
  if not ok then
    rawset(_G, 'ProjectWZMPageError', 'pcbarracks:picker:' .. tostring(name) .. ':' .. tostring(err))
    PB.logAdd('picker ' .. tostring(name) .. ' failed: ' .. tostring(err))
    st.hint = '打不开 ' .. name .. '（见 REPORT 待确认项）'
    if st.hintEl then pcall(function() st.hintEl:setText(st.hint) end) end
    return false end
  PB.logAdd('picker ' .. tostring(name) .. ' opened')
  return true
end

-- ---------------------------------------------------------------- 顶栏
-- 老外 tabBar（4002-4015）：本页在 4；其它页签先拆本页再走大厅的同一套动作。
function PB.tabBar(o, st)
  local ph = PB.ph()
  if not ph then return end
  ph.rect(o, -1200, -540, 2400, 86, PB.DARK, 0.95)
  ph.rect(o, -1200, -456, 2400, 4, PB.ACCENT, 1)
  ph.text(o, ph.android(st) and 'WZM' or 'WZM  PC', -930, -515, 420, 36, 30, PB.ACCENT)
  local tabs = { '对战', '武器', '干员', '兵营' }
  local tw = 18 * (#tabs - 1)
  for i = 1, #tabs do tw = tw + ph.TABW[i] end
  local x = -math.floor(tw / 2)
  for i, t in ipairs(tabs) do
    local w = ph.TABW[i]
    ph.text(o, t, x, -514, w, 34, (i == 4) and PB.WHITE or PB.GREY, LUI.Alignment.Center)
    if i == 4 then
      ph.rect(o, x + 10, -462, w - 20, 5, PB.ACCENT, 1)
    else
      local n = i
      PB.hit(o, 'WZMBkTab' .. i, x, -536, w, 80, function() PB.tabGo(n) end)
    end
    x = x + w + 18
  end
  ph.text(o, PB.name(st), 530, -514, 400, 34, 26, PB.WHITE, LUI.Alignment.Left)
end

-- 老外 G.pcGoTab（5000-5005）：先拆页，再走大厅已导出的同一套动作。
function PB.tabGo(n)
  local st = PB.cur
  if not st then return false end
  if n == 4 then return false end
  local d = st.deps
  local menu = st.menu
  PB.close(menu)
  if n == 1 then return true end
  local fn = (n == 2) and 'openGear' or ((n == 3) and 'openOperators' or nil)
  local wname = (n == 2) and 'gear' or ((n == 3) and 'operators' or nil)
  if fn and type(d) == 'table' and type(d[fn]) == 'function' then
    local ok, err = pcall(d[fn])
    if not ok then PB.logAdd('tab ' .. n .. ' failed: ' .. tostring(err)) end
    return ok
  end
  local w = wname and type(d) == 'table' and d[wname] or nil
  if w and type(d.press) == 'function' then pcall(d.press, w) return true end
  rawset(_G, 'ProjectWZMPageError', 'pcbarracks:unwired:' .. tostring(fn))
  PB.logAdd('unwired: ' .. tostring(fn))
  return false
end

-- 主菜单自己的 Please Wait 标签会盖在本页上（与 part_pcops 同一处理）：只钉我们自己钉的那个。
function PB.pinWait(menu)
  local pw = menu and menu.PleaseWait
  if not pw or pw._pchubPin then return end
  local ph = PB.ph()
  if not ph then return end
  if PB.waitA == nil then
    local ok, a = pcall(pw.GetAlpha, pw)
    if ok and a and a ~= 0 then PB.waitA = a end
  end
  ph.hideKeep(pw, 'pcbarracks')
end

function PB.unpinWait(menu)
  local pw = menu and menu.PleaseWait
  local ph = PB.ph()
  if pw and ph and pw._pchubPin == 'pcbarracks' then ph.unpin(pw, PB.waitA or 1) end
  PB.waitA = nil
end

function PB.alive(e)
  if not e then return false end
  local ok, par = pcall(PB._parent, e)
  if not ok then return true end
  return par ~= nil
end

function PB.onStack(menu)
  if not menu then return false end
  local ok, r = pcall(PB._onStack, menu)
  return ok and r == true
end

-- ---------------------------------------------------------------- 构建整页
function PB.build(preCard, preEmblem, preStats, pre)
  local st = PB.cur
  if not st then return nil end
  local ph = PB.ph()
  if not ph then return nil end
  local menu = st.menu
  local old = st.root
  st.root, st.ringEl, st.items = nil, nil, {}
  if old then pcall(PB._remove, old) end
  local o = LUI.UIButton.new()
  o.id = 'WZMBarracks'
  o:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  -- 整页根是按钮：空白处点击会被 LUI 交给根的第一个按钮（= PLAY 页签），页面会自己关掉。
  pcall(o.registerEventHandler, o, 'button_action', PB._swallow)
  pcall(o.registerEventHandler, o, 'button_action_disable', PB._swallow)
  st.root = o
  ph.rect(o, -1200, -540, 2400, 1080, 0, 0.86)
  PB.tabBar(o, st)

  -- 玩家卡（老外 5245-5248）：600x150 名片，左上 130x130 徽章
  if pre then
    st.cardIdx, st.emblemIdx = preCard, preEmblem
  else
    st.cardIdx, st.emblemIdx = PB.cardIdx(), PB.emblemIdx()
  end
  st.cardImg = PB.cardImg(st.cardIdx)
  st.emblemImg = PB.emblemImg(st.emblemIdx)
  ph.text(o, '玩 家 名 片', -930, -432, 600, 28, 24, PB.ACCENT)
  ph.rect(o, -930, -396, 600, 150, PB.PANEL, 1)
  if st.cardImg then
    PB.img(o, st.cardImg, -930, -396, 600, 150)
  else
    ph.text(o, '未 选 择 名 片', -700, -336, 340, 30, 22, PB.GREY, LUI.Alignment.Center)
  end
  if st.emblemImg then
    PB.img(o, st.emblemImg, -920, -386, 130, 130)
  else
    ph.rect(o, -920, -386, 130, 130, PB.TILE, 0.9)
    ph.text(o, '无 徽 章', -920, -330, 130, 24, 16, PB.GREY, LUI.Alignment.Center)
  end
  ph.text(o, PB.name(st), -930, -230, 600, 46, 42, PB.WHITE)
  local lvl = PB.level()
  st.levelEl = ph.text(o, lvl and ('等 级 ' .. lvl) or '等 级 —', -930, -180, 600, 26, 22, PB.GREY)

  -- 两个原生选择器按钮（老外 btn()，5255-5261）：600x84，左侧 6px 黄条
  local function btn(id, y, title, sub, act)
    ph.rect(o, -930, y, 600, 84, PB.PANEL, 0.95)
    ph.rect(o, -930, y, 6, 84, PB.ACCENT, 1)
    ph.text(o, title, -905, y + 10, 560, 36, 32, PB.WHITE)
    ph.text(o, sub, -905, y + 52, 560, 22, 18, PB.GREY)
    PB.hit(o, id, -930, y, 600, 84, act)
  end
  btn('WZMBkCard', -120, 'CALLING CARD', '选 择 其 他 玩 家 看 到 的 名 片', function() PB.openPicker('card') end)
  btn('WZMBkEmblem', -26, 'EMBLEM', '选 择 玩 家 卡 上 的 徽 章', function() PB.openPicker('emblem') end)

  -- 战绩（老外 5262-5276）：12 格 4x3；没有真值就整块「未统计」
  ph.text(o, '战 绩', -280, -432, 600, 28, 24, PB.ACCENT)
  local s
  if pre then s = preStats else s = PB.stats() end
  if s then
    st.statSig = PB.statSig(s)
    local vals = st.statVals
    if not vals then vals = {} st.statVals = vals end
    for i = 1, #PB.STATK do vals[i] = math.floor(tonumber(s[PB.STATK[i]]) or 0) end
  else
    st.statSig = 'none'
    st.statVals = nil
  end
  if s then
    local function n(k) return math.floor(tonumber(s[k]) or 0) end
    local tiles = {
      { '总场次', tostring(n('matches')) }, { '胜', tostring(n('wins')) },
      { '负', tostring(n('losses')) }, { '胜率', PB.ratio(n('wins'), n('losses')) },
      { '击杀', tostring(n('kills')) }, { '死亡', tostring(n('deaths')) },
      { 'K/D', PB.ratio(n('kills'), n('deaths')) }, { '助攻', tostring(n('assists')) },
      { '得分', tostring(n('score')) },
      { '每分钟得分', n('time') > 0 and tostring(math.floor(n('score') / (n('time') / 60) + 0.5)) or '0' },
      { '单局最高击杀', tostring(n('best')) }, { '游戏时长', PB.fmtTime(n('time')) },
    }
    for i, t in ipairs(tiles) do
      local c = (i - 1) % 4
      local r = math.floor((i - 1) / 4)
      local x = -280 + c * 305
      local y = -396 + r * 160
      ph.rect(o, x, y, 295, 150, PB.PANEL, 0.95)
      ph.text(o, t[1], x + 20, y + 16, 260, 24, 20, PB.GREY)
      ph.text(o, t[2], x + 20, y + 60, 260, 60, 56, PB.WHITE)
    end
    ph.text(o, '来 自 本 机 离 线 / 局 域 网 对 局', -280, 96, 1210, 24, 18, PB.GREY)
  else
    ph.rect(o, -280, -396, 1210, 150, PB.PANEL, 0.95)
    ph.text(o, '未 统 计', -260, -366, 600, 60, 52, PB.GREY)
    ph.text(o, '本包尚未接入对局战绩统计：上游 statTick 需要 settings 持久化（stat_*），见 REPORT',
      -260, -300, 1150, 24, 18, PB.GREY)
  end

  -- 底部（老外 5277-5280）：操作行 + BACK
  ph.rect(o, -1200, 488, 2400, 52, PB.DARK, 0.85)
  ph.text(o, 'A  选择        B  返回        左/右  切换', -660, 500, 1600, 28, 22, 14540253)
  PB.hit(o, 'WZMBack', -930, 470, 240, 60, function() PB.event('B') end)
  ph.text(o, 'BACK', -930, 482, 240, 34, 26, PB.WHITE, LUI.Alignment.Center)
  st.hintEl = ph.text(o, st.hint or '', -400, 440, 800, 24, 18, ph.HINTCOL, LUI.Alignment.Center)

  if not st.focusId or not st.items[#st.items] then st.focusId = 'WZMBkCard' end
  menu:addElement(o)
  st.menu.__labPcBarracks = o
  -- 盖住大厅（老外 5282）：hub 的根整块 alpha 0，拆页时还原
  local hub = (ph.cur and ph.cur.root) or nil
  if hub and ph.cur.menu == menu then
    st.hubRoot = hub
    pcall(hub.SetAlpha, hub, 0)
  end
  PB.pinWait(menu)
  PB.ring()
  return o
end

-- ---------------------------------------------------------------- 生命周期
function PB.open(menu, deps)
  if not menu then return nil end
  if not PB.ph() then
    rawset(_G, 'ProjectWZMPageError', 'pcbarracks:no-ph')
    return nil
  end
  deps = type(deps) == 'table' and deps or {}
  -- 老外 bkOpen 第一行（5237）：先关同层的其它 PC 覆盖页
  for _, f in ipairs({ 'pcOpsClose', 'pcLoadoutsClose' }) do
    local fn = M[f]
    if type(fn) == 'function' then pcall(fn, menu) end
  end
  local old = PB.cur
  if old and old.root then pcall(PB._remove, old.root) end
  local st = { menu = menu, deps = deps, items = {}, focusId = nil }
  PB.cur = st
  if not PB.build() then
    PB.cur = nil
    rawset(_G, 'ProjectWZMPageError', 'pcbarracks:build-failed')
    return nil
  end
  PB.logAdd('barracks page (card ' .. tostring(st.cardIdx) .. ', emblem ' .. tostring(st.emblemIdx) .. ')')
  return true
end

function PB.close(menu)
  local st = PB.cur
  PB.cur = nil
  PB.waitA = nil
  if not st then return false end
  if menu ~= nil and st.menu ~= menu then return false end   -- 旧菜单：只丢引用
  local o = st.root
  st.root = nil
  if o then pcall(PB._remove, o) end
  if st.hubRoot and PB.alive(st.hubRoot) then pcall(st.hubRoot.SetAlpha, st.hubRoot, 1) end
  PB.unpinWait(st.menu)
  if st.menu then pcall(function() st.menu.__labPcBarracks = nil end) end
  return true
end

-- 树/菜单被引擎拆掉：只丢引用，不碰任何控件。
function PB.drop(menu)
  local st = PB.cur
  PB.cur = nil
  PB.waitA = nil
  if st and st.menu and (menu == nil or st.menu == menu) then
    pcall(function() st.menu.__labPcBarracks = nil end)
  end
  return false
end

-- 每拍（M.pcBarracksTick / Lab.tick）：存活、离开大厅、类原生命令行刷新。
function PB.tick(menu)
  local st = PB.cur
  if not st then return false end
  PB.ticks = PB.ticks + 1
  if menu ~= nil and st.menu ~= menu then PB.drop(menu) return false end
  if (PB.ticks % 5) == 0 then
    if st.root and not PB.alive(st.root) then PB.drop(nil) return false end
    -- 大厅没了 / 换风格：本页必须跟着走，否则会盖在手机版大厅上
    if st.hubRoot and not PB.alive(st.hubRoot) then PB.close(st.menu) return false end
    if not PB.onStack(st.menu) then PB.close(st.menu) return false end
    PB.pinWait(st.menu)
  end
  -- 名片/徽章被原生选择器改了（或 lab 换了）：重画一次。选择器是另一个菜单，本页留在下面。
  if (PB.ticks % 10) == 1 then
    local c, e = PB.cardIdx(), PB.emblemIdx()
    local s = PB.stats()
    if c ~= st.cardIdx or e ~= st.emblemIdx or PB.statChanged(s) then
      PB.build(c, e, s, true)
    end
  end
  return true
end

-- 自注册到泵的到期表（返回值必须 nil：泵把非空返回值当成要交回桥的字符串）。
function PB.pumpTick()
  -- 稳态没开兵营页：Lab.tick 仍每拍调到这里，直接返回，省掉一次 pcall + tick 调用。
  if PB.cur == nil then return nil end
  local ok, err = pcall(PB.tick, nil)
  if not ok then
    rawset(_G, 'ProjectWZMPageError', 'pcbarracks-tick:' .. tostring(err))
    PB.logAdd('tick error: ' .. tostring(err))
    pcall(PB.close, nil)
  end
  return nil
end

-- ---------------------------------------------------------------- 页内按键
-- 上游 bk 页面只有两个动作 + 返回（navEvent 里没有专属分支）；本页补上方向键换焦点。
-- 返回 true = 本页吃掉这个键（供 PH.navKey / WZMPcHubNav 决定要不要继续转发）。
function PB.event(k)
  local st = PB.cur
  if not st or not st.root then return false end
  if type(k) ~= 'string' or k == '' then return false end
  if k == 'B' then PB.close(st.menu) return true end
  if k == 'A' then
    local it
    for _, x in ipairs(st.items) do if x.id == st.focusId then it = x end end
    if it and it.action then
      local ok, err = pcall(it.action)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'pcbarracks-event:' .. tostring(err)) end
      return true
    end
    return false
  end
  if k == 'L' or k == 'R' then
    PB.tabGo(k == 'R' and 1 or 3)   -- 兵营右边回到对战，左边去干员（上游 pcGoTab 的环）
    return true
  end
  if k == 'U' or k == 'D' or k == '<' or k == '>' then
    PB.focusMove((k == 'U' or k == '<') and -1 or 1)
    return true
  end
  return false
end

-- ============================================================================
-- 导出：M 是本 chunk 的模块表；PH.barracksEvent 给手柄/导航层用同一入口（返回 true 表示吃掉）。
-- ============================================================================
M.buildBarracks = PB.open
M.pcBarracksOpen = PB.open
M.pcBarracksClose = PB.close
M.pcBarracksTick = PB.tick
M.pcBarracksEvent = PB.event
M.pcBarracksIsOpen = function() return PB.cur ~= nil end
M.pcBarracksLog = function() return table.concat(PB.log, '\n') end
PH.barracksEvent = PB.event
PH.pcBarracksEvent = PB.event
PH.pcBarracksTick = PB.tick
PH.pcBarracksOpen = PB.open
PH.pcBarracksClose = PB.close

do
  local Lab = rawget(_G, 'Lab')
  if type(Lab) == 'table' and type(Lab.tick) == 'table' and type(Lab.tick.add) == 'function' then
    pcall(Lab.tick.add, 'pcbarracks', PB.pumpTick)
  end
end

-- ==================== part_match.lua ====================
-- ============================================================================
-- 高级玩法：局内规则（本地对局页「高级」子页用）
--
-- 这个文件会被拼进 lab_page.lua 的同一个 chunk（return M 之前），所以可以直接用
-- 上面已有的本地函数 / 常量：px() / mkTile() / mkLabel() / C_* / TS / YOFF / UIK / M。
-- 这里只放规则数据和规则行渲染函数，不排整页，也不改 lab_page 里已有的任何东西。
-- 自己的名字全部带 part 前缀，避免和页面里的本地名撞车。
--
-- 参考实现（外部素材只当数据，只抄逻辑，不抄偏移 / CModule）：
--   work/tmp/foreign/gfx.lua         老外 wzmGraphics.lua：模式说明、RULES 页
--   work/tmp/foreign/defaultLua.lua  模式表、规则真正写进引擎的地方
--     gfx.lua:1375-1382        MODEDESC（模式英文说明原文，en/desc 照抄这里）
--     gfx.lua:1440-1454        G.RULES（13 条引擎 MatchRules commonOption 字段）
--     gfx.lua:1638-1654        规则页渲染：每行分段按钮，GAME 档 = 不写，默认高亮
--     defaultLua.lua:556-570   ProjectWZMMPModes（13 个 ref + 英文名，dm/gun 是 ffa）
--     defaultLua.lua:844-854   规则进引擎的入口（MatchRules 三个哈希）
--     defaultLua.lua:910-916   custom.rules -> set('commonOption', field, value)
--
-- 规则怎么落地（结论）：他们这 13 条规则一条 dvar 都不用，全部走引擎的 MatchRules
-- commonOption 字段；我们的落点是 lab.matchRules，由 lab_boot 在起图前写 commonOption
-- （lab_boot.lua:1471-1496）。所以下面 partMatchRules 里没有 dvar 哈希，只有 field 名。
--
-- 页面契约（集成方直接按名字调）：
--   partRulesRows(parent, x, y, w, lab, commit, perCol)
--       规则表按行排，每行 76 高；lab 可以传整张 lab（自动取 lab.matchRules）也可以
--       直接传 lab.matchRules 这张表；点选写 lab[key] 后调 commit()。
--       perCol = 每列最多几行，默认 9（17 条 × 76 = 1292，一列放不下）。
--   partRulesDefaults(lab) 把缺省项补齐到 lab 里，返回补了几项（可选，打开页时调）。
-- ============================================================================

-- 模式列表真源只有 boot_page.lua 的 ProjectWZMMPModes（页面直接从 _G 读它）。
-- 不要在本文件再建第二份 ref / 中文名清单：两份必然分叉，页面会显示引擎开不起来的模式。

-- 局内规则：照 gfx.lua:1440-1454 的 RULES 页补齐（13 条）＋我们本来就有的 4 条
-- （开局倒计时 / 复活无敌 / 最后一搏 / 护甲）＝ 17 条。
--   key    = lab.matchRules 里的键（也是页面上按钮的 id 前缀）
--   cn     = 中文显示名
--   field  = 引擎 MatchRules commonOption 的字段名（老的 13 条就是他们的字段）
--   opts   = { 值, 显示文案 }，值 -1 = 「默认」= 不写这一项，交给模式自己的规则
--            （老外的 GAME 档同义，gfx.lua:1647/-1 与 defaultLua.lua:1911 的 -1）。
--   def    = 默认值。老键保持现在的数值（不改变现有行为），新键一律 -1。
--   write  = 落点，全是 lab.matchRules（没有一条需要 dvar）。
-- 注意单位：我们的 minutes 存「分钟」，lab_boot 写引擎时 ×60（lab_boot.lua:1482）；
-- 老外的 timeLimit 存秒。spawn 是我们自己的「复活无敌」，老外的 respawnDelay 是重生延迟，
-- 两个是不同字段，都收进来了。
local partMatchRules = {
  { key = 'score', cn = '分数上限', field = 'scoreLimit', def = 0, write = 'lab.matchRules',
    opts = { { 0, '默认' }, { 5, '5' }, { 10, '10' }, { 25, '25' }, { 50, '50' },
             { 75, '75' }, { 100, '100' }, { 150, '150' }, { 200, '200' }, { 300, '300' } } },
  { key = 'minutes', cn = '时间上限', field = 'timeLimit', def = 20, write = 'lab.matchRules',
    opts = { { 1, '1分' }, { 2, '2分' }, { 3, '3分' }, { 5, '5分' }, { 10, '10分' },
             { 15, '15分' }, { 20, '20分' }, { 30, '30分' }, { 0, '不限' } } },
  { key = 'start', cn = '开局倒计时', field = 'matchStartTime', def = 5, write = 'lab.matchRules',
    opts = { { 5, '5秒' }, { 10, '10秒' }, { 15, '15秒' }, { 20, '20秒' }, { 30, '30秒' } } },
  { key = 'spawn', cn = '复活无敌', field = 'spawnProtectionTime', def = 2, write = 'lab.matchRules',
    opts = { { 0, '关' }, { 0.5, '0.5秒' }, { 1, '1秒' }, { 1.5, '1.5秒' }, { 2, '2秒' } } },
  { key = 'friendlyFire', cn = '友军伤害', field = 'friendlyFire', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 0, '关' }, { 1, '开' }, { 2, '反射' }, { 3, '共享' } } },
  { key = 'lives', cn = '生命数', field = 'numLives', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 1, '1' }, { 2, '2' }, { 3, '3' }, { 5, '5' },
             { 10, '10' }, { 0, '无限' } } },
  { key = 'health', cn = '最大生命', field = 'maxHealth', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 30, '30' }, { 50, '50' }, { 100, '100' }, { 150, '150' },
             { 200, '200' }, { 250, '250' }, { 300, '300' }, { 500, '500' }, { 1000, '1000' } } },
  { key = 'respawn', cn = '重生延迟', field = 'respawnDelay', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 0, '0秒' }, { 1, '1秒' }, { 2, '2秒' }, { 3, '3秒' },
             { 5, '5秒' }, { 10, '10秒' } } },
  { key = 'wins', cn = '回合胜场', field = 'winLimit', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 1, '1' }, { 2, '2' }, { 3, '3' }, { 4, '4' },
             { 5, '5' }, { 6, '6' }, { 8, '8' }, { 10, '10' } } },
  { key = 'lastStand', cn = '最后一搏', field = 'lastStand', def = 1, write = 'lab.matchRules',
    opts = { { 0, '关' }, { 1, '开' } } },
  { key = 'armor', cn = '护甲', field = 'allowArmor', def = 1, write = 'lab.matchRules',
    opts = { { 0, '关' }, { 1, '开' } } },
  { key = 'radar', cn = '雷达常开', field = 'radarAlwaysOn', def = 1, write = 'lab.matchRules',
    opts = { { 0, '关' }, { 1, '开' } } },
  { key = 'hardcore', cn = '硬核模式', field = 'hardcoreModeOn', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 0, '关' }, { 1, '开' } } },
  { key = 'headshots', cn = '仅限爆头', field = 'headshotsOnly', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 0, '关' }, { 1, '开' } } },
  { key = 'killstreaks', cn = '连杀奖励', field = 'allowKillstreaks', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 0, '关' }, { 1, '开' } } },
  { key = 'perks', cn = '技能', field = 'allowPerks', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 0, '关' }, { 1, '开' } } },
  { key = 'killcam', cn = '击杀回放', field = 'showKillcam', def = -1, write = 'lab.matchRules',
    opts = { { -1, '默认' }, { 0, '关' }, { 1, '开' } } },
}

-- 接线注意（集成方，别漏）：
--   1) 页面只负责选；要让引擎真能开这 13 个模式，得把 lab_boot.lua:842-849 的
--      ProjectWZMMPModes 从 6 个补到同样 13 个（ref 必须一致）。
--   2) lab_page 的 commit() 会用 st 重建 lab.matchRules（lab_page.lua:330-333），
--      集成时把这 17 个 key 也放进 st，否则刚点完就被 commit 覆盖回旧值。
--   3) lab_boot 现在只往引擎写 score/minutes/start/spawn/armor/radar
--      （lab_boot.lua:1471-1496）；其余 11 条要它按 field 名补一次
--      opt(field, value)，-1 表示不写（保持模式自己的规则）。
--   4) 现行夹取：分数 50~300、时长 5~30 分钟（lab_boot.lua:1481-1482）。
--      所以分数 5/10/25 会被抬到 50，1/2/3 分钟会被抬到 5，时长「不限」会被写成
--      5 分钟 —— 这几档要放开夹取才真正生效。

-- 每列最多几行规则（17 × 76 = 1292，比 875 的主卡片区高，所以默认两列）。
local partRulesPerCol = 9
local partRulesRowH = 76

-- 和 lab_page 里那个本地 button 同一套做法（同样的参数、pcall 回调、paint 高亮）。
-- 那个 button 定义在 build()/buildCfg() 的函数体里，是本函数的局部变量，
-- 拼进来的这个文件看不见它，所以这里按原样复刻一份。
-- 回调必须 pcall：引擎在 UI 事件里抛错会连带整页崩，lab_page 里也是这么处理的，
-- 出错时写进 ProjectWZMPageError 留证据，不吞问题。
local function partMkBtn(parent, key, value, x, y, w, h, fn, size)
  local e = LUI.UIButton.new()
  e.id = key
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
  local fill = LUI.UIImage.new()
  fill:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  fill:SetRGBFromInt(C_OFF)
  e:addElement(fill)
  local fs = (size or 21) * TS
  local t = LUI.UIText.new()
  t:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(-w / 2), px(w / 2), px(-fs * 0.85), px(fs * 0.85))
  t:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
  t:SetFontSize(px(fs))
  t:SetAlignment(LUI.Alignment.Center)
  t:SetRGBFromInt(C_TXT)
  t:setText(value)
  e:addElement(t)
  e:registerEventHandler('button_action', function()
    local ok, err = pcall(fn)
    if not ok then
      rawset(_G, 'ProjectWZMPageError', 'match:' .. tostring(err))
    end
    return true
  end)
  parent:addElement(e)
  return e, fill, t
end

-- ---------------------------------------------------------------- 规则行
local function partRulesTarget(lab)
  if type(lab) ~= 'table' then return {} end
  if type(lab.matchRules) == 'table' then return lab.matchRules end
  return lab
end

-- 打开页时把缺的项补成默认值；-1 就是不写，交给模式自己的规则。
local function partRulesDefaults(lab)
  local t = partRulesTarget(lab)
  local n = 0
  for i = 1, #partMatchRules do
    local r = partMatchRules[i]
    if t[r.key] == nil then t[r.key] = r.def n = n + 1 end
  end
  return n
end

local function partRulesRows(parent, x, y, w, lab, commit, perCol)
  local t = partRulesTarget(lab)
  perCol = math.floor(tonumber(perCol) or partRulesPerCol)
  if perCol < 1 then perCol = partRulesPerCol end
  local n = #partMatchRules
  local ncols = math.ceil(n / perCol)
  local colGap = 16
  local colW = math.floor((w - (ncols - 1) * colGap) / ncols)
  local labelW = math.floor(colW * 0.24)
  if labelW > 190 then labelW = 190 elseif labelW < 120 then labelW = 120 end
  local areaW = colW - labelW - 28
  local rows = {}

  local function repaint(entry)
    local cur = tonumber(t[entry.rule.key])
    if cur == nil then cur = entry.rule.def end
    for k = 1, #entry.opts do
      local o = entry.opts[k]
      local on = (cur == o.val)
      if o.on ~= on then
        o.on = on
        o.fill:SetRGBFromInt(on and C_ON or C_OFF)
        o.text:SetRGBFromInt(on and C_TXT_ON or C_TXT)
      end
    end
  end

  for i = 1, n do
    local rule = partMatchRules[i]
    local col = math.floor((i - 1) / perCol)
    local row = (i - 1) % perCol
    local rx = x + col * (colW + colGap)
    local ry = y + row * partRulesRowH
    mkTile(parent, rx, ry, colW, partRulesRowH - 8, C_PANEL, 0.55)
    mkLabel(parent, rule.cn, rx + 14, ry + 8, labelW, partRulesRowH - 24, 20, C_TXT, LUI.Alignment.Left)
    local nopt = #rule.opts
    local gap = 6
    local bw = math.floor((areaW - (nopt - 1) * gap) / nopt)
    if bw < 40 then bw = 40 end
    local fs = 15
    if bw >= 108 then fs = 19 elseif bw >= 84 then fs = 17 end
    local entry = { rule = rule, opts = {} }
    for k = 1, nopt do
      local opt = rule.opts[k]
      local val = opt[1]
      local e, fill, txt = partMkBtn(parent, 'partrule_' .. rule.key .. '_' .. k, opt[2],
        rx + labelW + 18 + (k - 1) * (bw + gap), ry + 8, bw, partRulesRowH - 24, function()
          t[rule.key] = val
          if commit then commit() end
          repaint(entry)
        end, fs)
      -- partMkBtn 建好时 fill=C_OFF / text=C_TXT；未选中的项不用再写一遍。
      entry.opts[k] = { val = val, btn = e, fill = fill, text = txt, on = false }
    end
    rows[#rows + 1] = entry
  end
  for i = 1, #rows do repaint(rows[i]) end
  return { rows = n, cols = ncols, colW = colW, rowH = partRulesRowH,
           w = w, h = math.min(perCol, n) * partRulesRowH }
end

-- 这几个名字要能被页面里任何位置的代码按名字调到（拼进来的位置在 build() 后面，
-- 局部名不可见），所以挂到 _G 上；按项目规矩先 rawset。M 上也留一份方便集成。
rawset(_G, 'partRulesRows', partRulesRows)
rawset(_G, 'partRulesDefaults', partRulesDefaults)
rawset(_G, 'partMatchRules', partMatchRules)

M.partRulesRows = partRulesRows
M.partRulesDefaults = partRulesDefaults
M.partMatchRules = partMatchRules

-- ==================== part_br.lua ====================
-- ============================================================================
-- 战区（BR / 大逃杀）子页 —— 页面骨架里的一个子页模块 + 引导体写入清单
--
-- 按 part_match.lua 的约定写：本文件会被 clean_base.PAGE_PARTS
-- 拼进 lab_page.lua 的同一个 chunk（在 return M 之前），所以可以直接用上面已有的
-- 文件级 helper：px() / mkTile() / mkLabel() / C_* / TS / YOFF / M / pageScale()。
-- 自己的名字全部带 partBr 前缀；**不新增任何 _G 全局**，只在 M 上挂两个导出。
--
-- 页面契约（集成方按名字调）：
--   M.buildBrInto(parent, lab, done) -> refresh()
--       在 parent 里画「战区」子页：左列 4 行 / 右列 5 行，行距 88（硬约束）。
--       任何一次点选只做两件事：写 lab.brXxx、置 lab.pendingBR = true，然后调 done()。
--       绝不在这里写引擎 dvar / Lobby —— 那是引导体（lab_boot.lua）起图前那一拍的事，
--       写什么、写到哪、取值范围，全在 M.brWritePlan 里。
--   M.brWritePlan  纯数据表：lab.brXxx -> 落点 / 取值范围 / 证据等级。
--
-- 证据等级（AGENTS.md §5）：
--   static      老外源码里的原文位置，或我们 build 里已 static 确认的偏移/路径
--   runtime     设备上现场验证过（本文件**没有**任何一项是这个等级）
--   hypothesis  推断，不进正式逻辑 —— 这几项页面只存值，写入清单里 write = nil
-- ============================================================================

-- 两张 BR 图。sub = 该图的 BR 子模式串（写进字符串 dvar 用，见 brWritePlan）；
-- bots = 该图的人机上限（老外 defaultLua:601，佛丹斯科 31 是他们 DEV ERROR 5225 换来的）。
local partBrMaps = {
  { ref = 'mp_mgl_escape4',  cn = '重生岛',   sub = 'resurgence_mgl', bots = 48 },
  { ref = 'mp_mgl_verdansk', cn = '佛丹斯科', sub = 'resurgence_mgl', bots = 31 },
}

-- 引导体写入清单。字段固定：
--   key       lab 上的键（页面只写这个）
--   cn        中文名
--   write     引导体该写到哪（nil = 引擎侧暂无落点，页面只存值）
--   range     取值范围 / 夹取规则
--   evidence  static / runtime / hypothesis
--   note      依据与风险
local partBrWritePlan = {
  { key = 'brMap', cn = 'BR 地图与子模式', evidence = 'static',
    write = "lab.selectedMap = lab.brMap；地图 dvar '#x3ef237da69bb64ef6' = lab.brMap",
    range = 'mp_mgl_escape4 / mp_mgl_verdansk',
    note = '老外 defaultLua:596/927；我们 lab_boot 的 BR 分支起图前同样写这张图（refresh 里那一次写是为了' ..
           '让引擎预载，两者必须同一个值）。子模式串另由 ProjectWZMBRResurgence[map] 取。' },
  { key = 'brDifficulty', cn = '人机难度', evidence = 'static',
    write = 'Lobby.<398f97ff7edb8b4>(Lobby.BotTeams.FFA, math.min(v,3))',
    range = '0..3（新兵 / 普通 / 老兵 / 战神）',
    note = '老外 defaultLua:877 写引擎时一律 min(brDifficulty,3)：引擎的机器人难度只有 0..3，' ..
           'ELITE(4) 是他们原生导演（brd_set_diff + 0x21ef5d8）另加的一层，不是引擎档位。' ..
           '所以本页只给 0..3，不画 ELITE 档。' },
  { key = 'brBotsAlly', cn = '我方人机', evidence = 'static',
    write = 'Lobby.<e91bda4a0c29fab>(Lobby.BotTeams.FFA, brBotsAlly + brBotsEnemy)',
    range = '0..(本图人机上限-1)，且与 brBotsEnemy 之和不超上限',
    note = 'BR 里双方人机都算 FFA 池（老外 defaultLua:874-876），主机自己是 +1；' ..
           '我们 lab_boot 现有 assignBrBots 也是 FFA。上限取 ProjectWZMBRBots[map]。' },
  { key = 'brBotsEnemy', cn = '敌方人机', evidence = 'static',
    write = '同上（与 brBotsAlly 相加后一次写 FFA）',
    range = '1..本图人机上限',
    note = '至少 1，否则整局没有对手。上限 重生岛 48 / 佛丹斯科 31。' },
  { key = 'brSpawn', cn = '重生方式', evidence = 'static',
    write = "字符串 dvar '#x37611a2790a0bf7fe' = ('air' 时 ProjectWZMBRResurgence[map]，'ground' 时 '')",
    range = 'air / ground',
    note = '老外 defaultLua:739-741/870。air = 队友存活时倒计时后跳伞再部署（无古拉格），' ..
           'ground = 经典古拉格。**行为在 3.10 国服未做 runtime 验证**，异常时先回退到「不写这个 dvar」。' },
  { key = 'brPlane', cn = '进场动画（飞机）', evidence = 'static',
    write = "globalThis.labBrInfil.apply('ac130')（佛丹斯科）/ 'chopper'（其它图）；0 = 不调用",
    range = '1 开 / 0 关',
    note = '老外 bundle_js:807-871 造脚本字符串 dvar 2f5821f46995d1e2 让引擎播 C130/直升机进场；' ..
           'BR-C-OFFSETS §1.4 是 static 负结论：这个哈希在我们库里根本不存在，必须自己造节点。' ..
           '节点布局 +0x11/+0x14/+0x15 是 static，+0x12=8 是 hypothesis（模板里单独一行、默认关）。' },
  { key = 'brLootTable', cn = '物资表（等级）', evidence = 'static',
    write = "dvar '#x3e38e16d9fbf3fc43' = 'mp/loot/br/horizontal/loot_item_defs.csv'；" ..
            "dvar '#x3add02e4fff48882f' = 'mp/loot/br/<horizontal|resurgence_mgl>/loot_table_zones.csv'",
    range = 'auto（按图）/ horizontal / resurgence_mgl',
    note = '老外 defaultLua:871-872，我们 lab_boot 的 BR 分支同一对 dvar。auto = 佛丹斯科 horizontal、' ..
           '重生岛 resurgence_mgl。**只有这两套表**，没有「低/中/高」档；页面不伪造第三套。' },
  { key = 'brAirdrop', cn = '空投频率', evidence = 'hypothesis', write = nil,
    range = 'low / std / high（页面存值，暂无落点）',
    note = '老外实现里没有任何空投频率的写入点（gfx/defaultLua/js 全仓库 grep 不到），' ..
           '引擎侧也没有已知 dvar。按 AGENTS §5 不进正式逻辑：页面只存 lab.brAirdrop。' },
  { key = 'brCircle', cn = '安全区收缩速度', evidence = 'hypothesis', write = nil,
    range = 'slow / std / high（页面存值，暂无落点）',
    note = '安全圈在 C 侧是「读」的（BR-C-OFFSETS §4：0x56581f0 + 0x4359fd4/0x435a108），' ..
           '老外只拿它给机器人挑落点，没有改收缩速度的接口。页面只存值。' },
  { key = 'pendingBR', cn = '落盘约定', evidence = 'static',
    write = 'lab_boot 起图前读一次 lab.brXxx，读完把 lab.pendingBR 清掉',
    range = 'true / nil',
    note = '和现有 lab.pendingSettings 同一套脏标记做法（页面写值 + 置标记，引导体统一落盘）。' ..
           '本页每点一次都会置 true。' },
}

-- 页面本体。坐标：1080p 设计单位，x 属于 [-1080,1080]，y 属于 [-540,540]；
-- 锚点只用 0.5,0.5,0.5,0.5 + 绝对像素（mkLabel / mkTile / 本文件的 btn 都这么写）。
local function partBrClamp(v, lo, hi)
  v = tonumber(v)
  if v == nil then return lo end
  if v < lo then return lo elseif v > hi then return hi end
  return v
end

-- y0：第一行的 y（1080p 设计单位）。默认 -380（独占一页时的基线）；
-- 并进「基本」页时调用方传 -100，把上面两行「小队 / 总人数」让出来。
local function buildBrInto(parent, lab, done, y0)
  if parent == nil or type(lab) ~= 'table' then return nil end
  if type(done) ~= 'function' then done = nil end
  pageScale()

  -- 主卡内可用宽度 1860（x -780..1080），两列各 890、中缝 80。
  -- 旧值 X_L=-1020 会压到左栏页签轨道（-1080..-828）上，行标签被页签盖住看不见。
  local X_L, X_R = -780, 150      -- 两列的左边界（右列右边界 150+890=1040）
  local LBL_W   = 250             -- 行标签宽
  local BTN_X   = 260             -- 按钮区相对列左边界偏移
  local BTN_A   = 640             -- 按钮区总宽（列宽 890 - 标签 250）
  local ROW_H   = 76
  local STEP    = 88              -- 行距（硬约束 >= 88）
  local Y0      = tonumber(y0) or -380   -- 第一行（默认和下载页同一条基线）

  -- ---- 每次点选只做这两件事：写 lab.brXxx、置脏标记；引擎一个字节都不碰 ----
  local function commit()
    lab.pendingBR = true
    if done then done() end
  end

  -- ---- 默认值：只在第一次画时补，绝不覆盖玩家已经选过的值 ----
  local function mapInfo(ref)
    for i = 1, #partBrMaps do
      if partBrMaps[i].ref == ref then return partBrMaps[i] end
    end
    return nil
  end
  local function capNow()
    local m = mapInfo(lab.brMap)
    return m and m.bots or 31
  end

  if mapInfo(lab.brMap) == nil then
    lab.brMap = (lab.selectedMap == 'mp_mgl_verdansk') and 'mp_mgl_verdansk' or 'mp_mgl_escape4'
  end
  lab.brDifficulty = partBrClamp(lab.brDifficulty, 0, 3)
  if type(lab.brBotsAlly) ~= 'number' then lab.brBotsAlly = math.floor(capNow() / 2) end
  if type(lab.brBotsEnemy) ~= 'number' then lab.brBotsEnemy = capNow() - lab.brBotsAlly end
  lab.brBotsAlly = partBrClamp(lab.brBotsAlly, 0, capNow() - 1)
  lab.brBotsEnemy = partBrClamp(lab.brBotsEnemy, 1, capNow())
  if lab.brSpawn ~= 'ground' and lab.brSpawn ~= 'air' then lab.brSpawn = 'air' end
  if lab.brPlane == nil then lab.brPlane = 0 end
  if lab.brLootTable ~= 'horizontal' and lab.brLootTable ~= 'resurgence_mgl' then
    lab.brLootTable = 'auto'
  end
  if lab.brAirdrop ~= 'low' and lab.brAirdrop ~= 'high' then lab.brAirdrop = 'std' end
  if lab.brCircle ~= 'slow' and lab.brCircle ~= 'fast' then lab.brCircle = 'std' end

  -- ---- 三种控件：按钮 / 单选行 / 加减行 ----
  -- 按钮：文字做按钮的子元素（不另铺同位文字层，免得挡住点击）。
  local function btn(key, label, x, y, w, h, fn, size)
    local e = LUI.UIButton.new()
    e.id = key
    e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
    local fill = LUI.UIImage.new()
    fill:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
    fill:SetRGBFromInt(C_OFF)
    e:addElement(fill)
    local fs = (size or 19) * TS
    local t = LUI.UIText.new()
    t:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(4 - w / 2), px(w / 2 - 4), px(-fs * 0.75), px(fs * 0.75))
    t:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
    t:SetFontSize(px(fs))
    t:SetAlignment(LUI.Alignment.Center)
    t:SetRGBFromInt(C_TXT)
    t:setText(label)
    e:addElement(t)
    e:registerEventHandler('button_action', function()
      local ok, err = pcall(fn)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'br:' .. tostring(err)) end
      return true
    end)
    parent:addElement(e)
    return { btn = e, fill = fill, text = t, on = false }
  end

  local refreshers = {}
  local function addRefresher(f) refreshers[#refreshers + 1] = f end

  -- 单选行：标签 + n 个等宽按钮；选中态黄底深字。
  local function pickRow(key, x, y, label, opts, getv, setv)
    mkLabel(parent, label, x, y + 20, LBL_W, 36, 19, C_DIM, LUI.Alignment.Left)
    local n = #opts
    local bw = math.floor((BTN_A - (n - 1) * 10) / n)
    local cells = {}
    local function repaint()
      local cur = getv()
      for i = 1, n do
        local on = (opts[i].val == cur)
        if cells[i].on ~= on then
          cells[i].on = on
          cells[i].fill:SetRGBFromInt(on and C_ON or C_OFF)
          cells[i].text:SetRGBFromInt(on and C_TXT_ON or C_TXT)
        end
      end
    end
    for i = 1, n do
      local o = opts[i]
      cells[i] = btn(key .. '_' .. tostring(o.val), o.cn, x + BTN_X + (i - 1) * (bw + 10), y, bw, ROW_H,
        function()
          setv(o.val)
          commit()
          repaint()
        end, 19)
    end
    repaint()
    addRefresher(repaint)
    return repaint
  end

  -- 加减行：标签 + [-] 数值 [+]；范围由 rangefn() 现算（换图时上限会变）。
  -- rangefn() 必须同时返回 (下界, 上界)，减号用第一个、加号用第二个。
  local function stepRow(key, x, y, label, getv, setv, rangefn)
    mkLabel(parent, label, x, y + 20, LBL_W, 36, 19, C_DIM, LUI.Alignment.Left)
    local num = mkLabel(parent, '', x + BTN_X + 160, y + 16, 240, 44, 26, C_TXT, LUI.Alignment.Center)
    local lastV, drawn = nil, false
    local function repaint()
      local v = getv()
      if drawn and v == lastV then return end
      drawn, lastV = true, v
      num:setText(tostring(v))
    end
    btn(key .. '_minus', '-', x + BTN_X, y, 150, ROW_H, function()
      local lo = rangefn()
      setv(math.max(lo, getv() - 1))
      commit()
      repaint()
    end, 28)
    btn(key .. '_plus', '+', x + BTN_X + 410, y, 150, ROW_H, function()
      local _, hi = rangefn()
      setv(math.min(hi, getv() + 1))
      commit()
      repaint()
    end, 28)
    repaint()
    addRefresher(repaint)
    return repaint
  end

  -- 换图：先夹人数（新图上限可能更小），再让所有行重画。
  local function setMap(ref)
    lab.brMap = ref
    local cap = capNow()
    lab.brBotsAlly = partBrClamp(lab.brBotsAlly, 0, cap - 1)
    lab.brBotsEnemy = partBrClamp(lab.brBotsEnemy, 1, cap)
    if lab.brBotsAlly + lab.brBotsEnemy > cap then
      lab.brBotsEnemy = math.max(1, cap - lab.brBotsAlly)
    end
    -- 不在这里 commit：pickRow 的 handler 在 setv() 之后统一 commit 一次；
    -- 两处都 commit 会让 done() 被调两次（落盘跟着跑两遍）。
  end

  -- ---- 左列：难度 / 我方人机 / 敌方人机 / 玩法 ----
  local y = Y0
  pickRow('brdiff', X_L, y, '人机难度', {
    { val = 0, cn = '新兵' }, { val = 1, cn = '普通' },
    { val = 2, cn = '老兵' }, { val = 3, cn = '战神' },
  }, function() return lab.brDifficulty end, function(v) lab.brDifficulty = partBrClamp(v, 0, 3) end)
  y = y + STEP
  stepRow('brally', X_L, y, '我方人机', function() return lab.brBotsAlly end, function(v)
    lab.brBotsAlly = partBrClamp(v, 0, capNow() - 1)
  end, function() return 0, capNow() - 1 end)
  y = y + STEP
  stepRow('brenemy', X_L, y, '敌方人机', function() return lab.brBotsEnemy end, function(v)
    lab.brBotsEnemy = partBrClamp(v, 1, capNow())
  end, function() return 1, capNow() end)
  y = y + STEP
  pickRow('brmap', X_L, y, '玩法 / 地图', {
    { val = 'mp_mgl_escape4', cn = '重生岛' }, { val = 'mp_mgl_verdansk', cn = '佛丹斯科' },
  }, function() return lab.brMap end, setMap)

  local yLeftEnd = y + ROW_H + 12
  local sumLbl = mkLabel(parent, '', X_L, yLeftEnd, LBL_W + BTN_A, 34, 18, C_HINT, LUI.Alignment.Left)

  -- ---- 右列：重生方式 / 进场动画 / 物资表 / 空投频率 / 安全区收缩 ----
  local yr = Y0
  pickRow('brspawn', X_R, yr, '重生方式', {
    { val = 'air', cn = '空中重生' }, { val = 'ground', cn = '地面重生' },
  }, function() return lab.brSpawn end, function(v) lab.brSpawn = v end)
  yr = yr + STEP
  pickRow('brplane', X_R, yr, '进场动画（飞机）', {
    { val = 1, cn = '开' }, { val = 0, cn = '关' },
  }, function() return lab.brPlane end, function(v) lab.brPlane = v end)
  yr = yr + STEP
  pickRow('brloot', X_R, yr, '物资表（等级）', {
    { val = 'auto', cn = '自动' }, { val = 'horizontal', cn = '通用' },
    { val = 'resurgence_mgl', cn = '重生岛' },
  }, function() return lab.brLootTable end, function(v) lab.brLootTable = v end)
  yr = yr + STEP
  pickRow('brairdrop', X_R, yr, '空投频率（未接通）', {
    { val = 'low', cn = '低' }, { val = 'std', cn = '标准' }, { val = 'high', cn = '高' },
  }, function() return lab.brAirdrop end, function(v) lab.brAirdrop = v end)
  yr = yr + STEP
  pickRow('brcircle', X_R, yr, '安全区收缩（未接通）', {
    { val = 'slow', cn = '慢' }, { val = 'std', cn = '标准' }, { val = 'fast', cn = '快' },
  }, function() return lab.brCircle end, function(v) lab.brCircle = v end)

  local yRightEnd = yr + ROW_H + 12
  mkLabel(parent, '空投频率 / 安全区收缩：引擎侧暂无写入点，先存值（见 M.brWritePlan 的 hypothesis 两项）。',
    X_R, yRightEnd, LBL_W + BTN_A, 30, 16, C_HINT, LUI.Alignment.Left)

  -- 中缝：一条竖线，把两列分开（纯装饰，不参与点击）。
  mkTile(parent, 135, Y0 - 4, 2, 5 * STEP + 8, C_OFF, 0.45)

  -- ---- 外部刷新入口（页面切回来 / 别的子页改了人数时调一次） ----
  local sumA, sumE, sumMap, sumCap
  local function refresh()
    for i = 1, #refreshers do refreshers[i]() end
    local cap = capNow()
    local m = mapInfo(lab.brMap)
    if sumA ~= lab.brBotsAlly or sumE ~= lab.brBotsEnemy or sumMap ~= lab.brMap or sumCap ~= cap then
      sumA, sumE, sumMap, sumCap = lab.brBotsAlly, lab.brBotsEnemy, lab.brMap, cap
      sumLbl:setText('本图 ' .. (m and m.cn or '?') .. '：合计 ' .. (lab.brBotsAlly + lab.brBotsEnemy) ..
        ' 人机（上限 ' .. cap .. '），子模式串 ' .. (m and m.sub or '?'))
    end
  end
  refresh()
  return refresh
end

M.buildBrInto = buildBrInto
M.brWritePlan = partBrWritePlan

-- ==================== part_lanroom.lua ====================
-- ============================================================================
-- part_lanroom.lua —— 局域网房间页（自绘，代替进入别人房间后的原生大厅）
--
-- 为什么单独一页：join 成功后引擎的 MainMenuMobile 会被 party UI 重建/闪屏；
-- 再把玩家放回原生大厅等于把不稳定的世界重新交给他。这里只读 party DataSource，
-- 画固定玩家行、主机设置提示和「配装 / 退出房间 / 开始游戏」。不改任何引擎
-- selection，不 LoadFile 重建 MainMenu（那正是「加入后一直闪大厅」的路径）。
--
-- 拼在 lab_page.lua 的同一个 chunk（return M 之前），直接复用 px/mkLabel/mkTile/
-- fullscreen/setVisible/C_*；重新打开/从局内回来时整个 builder 会重建新对象，
-- 旧 VM 的控件引用绝不跨 VM 使用（pcall 兜不住已释放控件上的原生调用）。
-- ============================================================================

-- 只读 roster；与 lab_page.lua 原 lanPlayers 的过滤规则一致（xuid<2^32 是人机）。
-- 返回名字/房主标志/自己/方阵（team: 1 战术核心、2 特别小组、0 未分配）。
-- out 只在 refresh 内部传：复位同一张缓冲里的条目表，避免每拍重建玩家行表；
-- 不传 out 的公开调用仍返回一张全新的表（条目也是新的），与旧语义一致。
-- 房间页每秒 refresh 一次；DataSource 对象与路径串缓存复用，去掉每拍 5×N 个
-- ds.new() + pcall 闭包（reverse/engine/deep2/cpu-perf-deep.md §3.3：泵内 Lua 调用贵）。
-- 缓存按 ds 表身份失效；某个 GetValue 抛错只清这一条，下一拍重建，与原来逐项 pcall 同义。
-- 整个页面是同一个 chunk，不能再加 chunk 级 local（Lua 5.1 上限 200），缓存挂在模块表 M。
M._lanRoomRosterCache = { ds = {}, empty = {} }
local function partLanRoomRoster(lab, out)
  local list = out or {}
  local rc = M._lanRoomRosterCache
  local count = 0
  local n = 0
  if type(Lobby) == 'table' and type(Lobby.GetCurrentNumLobbyMembers) == 'function' then
    local ok, v = pcall(Lobby.GetCurrentNumLobbyMembers, 0)
    if ok then n = tonumber(v) or 0 end
  end
  local ds = type(LUI) == 'table' and LUI.DataSourceInGlobalModel or nil
  if type(ds) == 'table' and type(ds.new) == 'function' then
    local paths = rc.paths
    local getv = rc.get
    local cache = rc.ds
    if rc.dsOwner ~= ds then
      rc.dsOwner = ds
      for k in pairs(cache) do cache[k] = nil end
    end
    local meName = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
    for i = 0, math.min(n, 18) - 1 do
      local p = paths[i]
      local xuid = tonumber(getv(ds, cache, p[3]))
      if not (xuid and xuid < 4294967296) then
        local name = tostring(getv(ds, cache, p[1]) or ''):gsub('%(.*$', '')
        if name ~= '' and not name:find('xhash', 1, true) and name:sub(1, 1) ~= '@' then
          local idx = tonumber(getv(ds, cache, p[2]))
          local mine = getv(ds, cache, p[4])
          local team = tonumber(getv(ds, cache, p[5]))
          local isMe = (mine == true) or (meName ~= '' and name == meName)
          local isHost = (idx == 0)
          count = count + 1
          local it = list[count]
          if it then
            it.name, it.host, it.me = name, isHost, isMe
            it.idx, it.xuid, it.team = idx, xuid, team
          else
            list[count] = { name = name, host = isHost, me = isMe,
                            idx = idx, xuid = xuid, team = team }
          end
        end
      end
    end
  end
  if count == 0 then
    local nm = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
    if nm == '' and type(Lobby) == 'table' and type(Lobby.GetLobbyHostGamertag) == 'function' then
      local ok, v = pcall(Lobby.GetLobbyHostGamertag, 0)
      if ok then nm = tostring(v or '') end
    end
    if nm:find('xhash', 1, true) or nm:sub(1, 1) == '@' then nm = '' end
    if nm == '' then nm = '你' end
    local st = rawget(_G, 'ProjectWZMLanState')
    local host = rawget(_G, 'ProjectWZMLanHosting') == true or
                 (type(st) == 'table' and (st.hosting == true or st.hosting == 1))
    local team = tonumber(lab and lab.side)
    count = 1
    local it = list[1]
    if it then
      it.name, it.host, it.me = nm, host, true
      it.idx, it.xuid, it.team = 0, nil, team
    else
      list[1] = { name = nm, host = host, me = true, idx = 0, team = team }
    end
  end
  for i = count + 1, #list do list[i] = nil end
  table.sort(list, rc.less)
  return list
end

M._lanRoomRosterCache.value = function(dsObj) return dsObj:GetValue(0) end

M._lanRoomRosterCache.get = function(ds, cache, path)
  local d = cache[path]
  if d == nil then
    local ok, v = pcall(ds.new, path)
    if not ok or v == nil then return nil end
    d = v
    cache[path] = d
  end
  local ok, v = pcall(M._lanRoomRosterCache.value, d)
  if not ok then
    cache[path] = nil
    return nil
  end
  return v
end

M._lanRoomRosterCache.less = function(a, b)
  if a.host ~= b.host then return a.host == true end
  return (tonumber(a.idx) or 999) < (tonumber(b.idx) or 999)
end

M._lanRoomRosterCache.init = function()
  local paths = {}
  for i = 0, 17 do
    local p = 'alwaysLoaded.activeParty.members.' .. i .. '.'
    paths[i] = { p .. 'gamertag', p .. 'memberIndex', p .. 'xuid',
                 p .. 'isMyPlayer', p .. 'team' }
  end
  M._lanRoomRosterCache.paths = paths
end
M._lanRoomRosterCache.init()

M.lanRoomRoster = partLanRoomRoster

function M.buildRoom(parent)
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  if type(lab) ~= 'table' or not parent then return nil end
  pageScale()
  -- 原生 MainMenuMobile 之上盖一整屏自绘层（不 RequestAddMenu、不改 menu stack）。
  -- 进原生 Gear Up 时引擎会把 Gear Up 菜单压在 MainMenu 之上；返回后这层还在。
  local menu = fullscreen()
  local bg = LUI.UIImage.new()
  bg:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  bg:SetRGBFromInt(0x0c1015)
  bg:SetAlpha(0.97)
  menu:addElement(bg)
  parent:addElement(menu)

  local role = 'solo'
  local leaving = false
  local startBtn, leaveBtn, gearBtn, waitLbl
  local sideButtons = {}
  local sideAskWant, sideAskKey, sideAskN = nil, nil, 0
  local rosterBuf, teamSigBuf, sigParts = {}, {}, {}
  local rowCache, rowShown, sideShown = {}, {}, {}
  local startShown, waitShown, leaveShown = false, false, nil

  -- 整屏底。nativeBase 保留的 mobilegmsmenu 部件盖不住这里；我们自己的标题画在底上。
  mkTile(menu, -1090, -470, 2180, 900, C_PANEL, 0.94)

  local roleLabel = mkLabel(menu, '局域网房间', -1040, -443, 2000, 48, 30, C_TXT, LUI.Alignment.Left)
  local subLabel  = mkLabel(menu, '', -1040, -397, 2020, 30, 18, C_HINT, LUI.Alignment.Left)

  -- 左：房间信息 / 状态；右：固定 12 行玩家。
  mkTile(menu, -1040, -350, 900, 610, C_PANEL, 0.55)
  mkTile(menu, -100, -350, 1060, 610, C_PANEL, 0.55)
  mkLabel(menu, '房间信息', -1015, -326, 420, 46, 26, C_TXT, LUI.Alignment.Left)
  mkLabel(menu, '玩家', -75, -326, 260, 46, 26, C_TXT, LUI.Alignment.Left)
  local countLabel = mkLabel(menu, '', 650, -322, 360, 42, 20, C_DIM, LUI.Alignment.Right)

  local roleLine   = mkLabel(menu, '', -1015, -272, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local hostLine   = mkLabel(menu, '', -1015, -230, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local mapLine    = mkLabel(menu, '', -1015, -188, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local modeLine   = mkLabel(menu, '', -1015, -146, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local botsLine   = mkLabel(menu, '', -1015, -104, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local peopleLine = mkLabel(menu, '', -1015, -62, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local addrLine   = mkLabel(menu, '', -1015, -20, 860, 36, 19, C_DIM, LUI.Alignment.Left)
  local stateLine  = mkLabel(menu, '', -1015, 42, 860, 36, 19, C_ON, LUI.Alignment.Left)
  local hintLine   = mkLabel(menu, '', -1015, 88, 860, 64, 18, C_HINT, LUI.Alignment.Left)
  local keepLine   = mkLabel(menu, '对局结束后房间会保留，大家会回到这里等房主开下一局。', -1015, 162, 860, 60, 18, C_HINT, LUI.Alignment.Left)

  local rowBoxes, rowName, rowTeam, rowTag = {}, {}, {}, {}
  for i = 1, 12 do
    local y = -278 + (i - 1) * 41
    local box = fullscreen() menu:addElement(box)
    mkTile(box, -75, y, 1010, 38, C_PANEL, 0.5)
    rowName[i] = mkLabel(box, '', -55, y + 1, 470, 36, 20, C_TXT, LUI.Alignment.Left)
    rowTeam[i] = mkLabel(box, '', 450, y + 1, 230, 36, 17, C_DIM, LUI.Alignment.Left)
    rowTag[i]  = mkLabel(box, '', 730, y + 1, 250, 36, 17, C_DIM, LUI.Alignment.Right)
    setVisible(box, false)
    rowShown[i] = false
    rowBoxes[i] = box
  end

  local function roomButton(id, label, x, y, w, h, fn, size, accent)
    local e = LUI.UIButton.new()
    e.id = id
    e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
    local fill = LUI.UIImage.new()
    fill:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
    fill:SetRGBFromInt(accent and C_ON or C_OFF)
    e:addElement(fill)
    local fs = (size or 22) * TS
    local t = LUI.UIText.new()
    t:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(-w / 2), px(w / 2), px(-fs * 0.85), px(fs * 0.85))
    t:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
    t:SetFontSize(px(fs))
    t:SetAlignment(LUI.Alignment.Center)
    t:SetRGBFromInt(accent and C_TXT_ON or C_TXT)
    t:setText(label)
    e:addElement(t)
    e:registerEventHandler('button_action', function()
      local ok, err = pcall(fn)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'lanroom:' .. tostring(err)) end
      return true
    end)
    menu:addElement(e)
    return e, t, fill
  end

  -- 找原生 main menu 上的 tab3（已验证：press 后 top.name == MobileCustomizationHub）。
  -- 只在按下按钮时重新查整棵树，缓存会在 MainMenu 重建后变旧。
  local function findDeep(root, id, depth)
    if not root or depth > 10 then return nil end
    local eid = nil
    pcall(function() eid = root.id end)
    if eid == id then return root end
    local c = nil
    pcall(function() c = root:getFirstChild() end)
    local k = 0
    while c and k < 240 do
      k = k + 1
      local r = findDeep(c, id, depth + 1)
      if r then return r end
      local nx = nil
      pcall(function() nx = c:getNextSibling() end)
      c = nx
    end
    return nil
  end

  -- 房主/guest 都从当前 MainMenu 上找原生入口（配装 tab3 / 游戏设置 SettingsButton）。
  local function mainMenuNow()
    local fm = LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
    for _, mi in ipairs(fm.menuInfoStack or {}) do
      if mi.name == 'MainMenuMobile' and mi.menu then return mi.menu end
    end
    -- labmodeselect 打开后 MainMenu 不在 menuInfoStack 了（栈里只有本页），但选择卡控件还活着；
    -- 沿它往上走回原 MainMenu 树，tabNavigator/tab3 仍可 processEvent。
    local anchor = lab.mapChoiceButton or rawget(_G, 'ProjectWZMModeCard')
    if anchor then
      local root = anchor
      for _ = 1, 12 do
        local ok, p = pcall(function() return root:getParent() end)
        if not ok or not p then break end
        root = p
      end
      return root
    end
  end

  local function pressMainWidget(whereId, widgetId)
    local mainMenu = mainMenuNow()
    local nav = mainMenu and (whereId and findDeep(mainMenu, whereId, 0) or mainMenu)
    local w = nav and findDeep(nav, widgetId, 0)
    if not w then
      rawset(_G, 'ProjectWZMPageError', 'lanroom:widget-missing:' .. widgetId)
      pcall(function() hintLine:setText('未找到原生入口（' .. widgetId .. '），请返回大厅后重试') end)
      return false
    end
    local ok = pcall(function() w:processEvent({ name = 'button_action', controller = 0, target = w }) end)
    if not ok then rawset(_G, 'ProjectWZMPageError', 'lanroom:press-failed:' .. widgetId) end
    return ok
  end

  local function openGear() return pressMainWidget('tabNavigator', 'tab3') end
  -- 与 PC hub 的「游戏设置」同一个原生 SettingsButton；退出设置后 MainMenu 与这层 overlay 都还在。
  local function openSettings() return pressMainWidget(nil, 'SettingsButton') end

  local function sideTeamTick(list, roleName, n)
    if roleName ~= 'guest' then
      sideAskWant, sideAskKey, sideAskN = nil, nil, 0
      return
    end
    local cur
    for i = 1, #list do if list[i].me then cur = tonumber(list[i].team) break end end
    local want = (tonumber(lab.side) == 1) and 1 or 2
    local key = n * 8 + want * 2 + (lab.sideRandom and 1 or 0)
    if sideAskWant ~= want or sideAskKey ~= key then
      sideAskWant, sideAskKey, sideAskN = want, key, 0
    end
    if cur == want then sideAskN = 0 return end
    if (sideAskN or 0) >= 5 then return end
    -- otherwzm sideTeamTick: guest 通过游戏自己的 party_requestTeam 向 host 请求所在队；
    -- pinHostTeam 已封装 Engine console 调用（boot_page.lua），这里不再猜别的入口。
    local pin = rawget(_G, '__labPinHostTeam')
    if type(pin) == 'function' then
      sideAskN = (sideAskN or 0) + 1
      pcall(pin, want)
    end
  end

  local function refresh()
    local st = rawget(_G, 'ProjectWZMLanState')
    if type(st) ~= 'table' then st = M._lanRoomRosterCache.empty end
    local list = partLanRoomRoster(lab, rosterBuf)
    local n = #list
    local roleName = nil
    local rf = rawget(_G, 'ProjectWZMLanRole')
    if type(rf) == 'function' then
      local ok, r = pcall(rf)
      if ok then roleName = r end
    end
    local host = roleName == 'host'
    if roleName ~= 'host' and roleName ~= 'guest' and roleName ~= 'solo' then
      -- 旧 VM/旧构建缺 helper 时回退旧判定；我们的构建里 gate 与页面必须同一结论。
      host = rawget(_G, 'ProjectWZMLanHosting') == true
      if not host and (st.hosting == true or st.hosting == 1) then host = true end
      if not host then
        local ok, h = pcall(function()
          return Lobby.AreWePrivatePartyHost and Lobby.AreWePrivatePartyHost() or false
        end)
        if ok and h == true then host = true end
      end
      roleName = host and 'host' or ((n > 1) and 'guest' or 'solo')
    end
    local joinAt = tonumber(lab.lanRoomJoinAt) or 0
    local joining = (not host) and (n <= 1) and joinAt > 0 and (os.time() - joinAt) < 30
    role = joining and 'joining' or roleName

    local hostName = nil
    for i = 1, #list do if list[i].host then hostName = list[i].name break end end
    if not hostName and host then
      for i = 1, #list do if list[i].me then hostName = list[i].name break end end
    end
    if not hostName then hostName = '未知房主' end

    local stateTxt, hintTxt, roleTxt
    if role == 'host' then
      roleTxt = '局域网房间 · 你是房主 · 等待玩家加入'
      stateTxt = '房间已开启：本机在『局域网』中应答搜索'
      hintTxt = '其他玩家在「加入房间」搜索或输入本机 IP。多人或大逃杀选好后，人齐点「开始游戏」；加入者不要改房主的地图/难度。'
    elseif role == 'guest' then
      roleTxt = '局域网房间 · 已加入 ' .. hostName .. ' 的房间'
      stateTxt = '已加入，等待房主开始游戏'
      hintTxt = '等待期间可点「配装」调整装备；请勿按原生大厅的开始键。'
    elseif role == 'joining' then
      roleTxt = '局域网房间 · 正在加入…'
      stateTxt = tostring(st.status or '正在加入对局 …')
      hintTxt = '已发出加入请求，正在查找房主；失败时可点「退出房间」返回。'
    else
      roleTxt = '局域网房间'
      stateTxt = '当前不在有效房间内'
      hintTxt = '请在「加入房间」搜索，或回到大厅点「选择模式」重新开始。'
    end

    local mapRef = tostring(lab.selectedMap or '')
    local mapTxt, modeTxt, botsTxt
    if role == 'host' then
      local mn = mapRef
      for _, m in ipairs(rawget(_G, 'ProjectWZMMPMaps') or {}) do if m.ref == mapRef then mn = m.name end end
      for _, m in ipairs(BR_MAPS or {}) do if m.ref == mapRef then mn = m.name end end
      local md = tostring(lab.mpMode or 'war')
      for _, m in ipairs(rawget(_G, 'ProjectWZMMPModes') or {}) do if m.ref == md then md = m.name end end
      mapTxt = '地图：' .. tostring(mn)
      modeTxt = '玩法：' .. tostring(md)
      local ff = tonumber(lab.friendlyBots) or 0
      local ee = tonumber(lab.enemyBots) or 0
      local bd = tonumber(lab.botDifficulty) or 0
      botsTxt = '人机：我方 ' .. ff .. ' · 敌方 ' .. ee .. ' · 难度 ' .. (BOT_NAMES[bd + 1] or BOT_NAMES[1])
    else
      mapTxt = '地图：由房主决定（主机设置尚未同步）'
      modeTxt = '玩法：由房主决定'
      botsTxt = '人机：由房主决定'
    end

    local side = (tonumber(lab.side) == 1) and '战术核心' or '特别小组'
    local sideText = lab.sideRandom and ('随机（本次 ' .. side .. '）') or side
    sideTeamTick(list, roleName, n)
    local hostWho = hostName
    local addr = tostring(st.ip or '--') .. ':' .. tostring(st.port or 26016)
      .. '  ·  ' .. tostring(st.kind or '--')
    local teamSig = teamSigBuf
    for i = 1, n do teamSig[i] = tostring(list[i].team or '') end
    local sp = sigParts
    sp[1], sp[2], sp[3] = role, tostring(n), hostName
    sp[4], sp[5], sp[6] = mapTxt, modeTxt, botsTxt
    sp[7], sp[8], sp[9] = sideText, hostWho, addr
    sp[10], sp[11], sp[12] = stateTxt, hintTxt, table.concat(teamSig, ',', 1, n)
    sp[13] = tostring(lab.sideRandom and 1 or 0)
    local sig = table.concat(sp, '|', 1, 13)
    if sig == menu.__labRoomSig then return end
    menu.__labRoomSig = sig

    roleLabel:setText(roleTxt)
    roleLabel:SetRGBFromInt(role == 'guest' and C_ON or C_TXT)
    subLabel:setText(role == 'host' and '主持局域网房间 · 准备好后开始对局' or
      (role == 'guest' and '等待房主开局 · 你可以随时打开配装' or
       (role == 'joining' and '正在查找房主并加入房间…' or '未加入房间')))
    roleLine:setText('身份：' .. (role == 'host' and '房主' or (role == 'guest' and '加入玩家' or '未加入')))
    hostLine:setText('房主：' .. hostWho)
    mapLine:setText(mapTxt)
    modeLine:setText(modeTxt)
    botsLine:setText(botsTxt)
    peopleLine:setText('你的阵营：' .. sideText .. '  ·  玩家 ' .. n .. ' / 12')
    addrLine:setText('本机：' .. addr)
    stateLine:setText(stateTxt)
    hintLine:setText(hintTxt)
    countLabel:setText(n .. ' 名玩家')
    local showStart = (role == 'host') and not leaving
    if startShown ~= showStart then
      startShown = showStart
      setVisible(startBtn, showStart)
    end
    local showWait = role ~= 'host'
    if waitShown ~= showWait then
      waitShown = showWait
      setVisible(waitLbl, showWait)
    end
    waitLbl:setText(role == 'guest' and '等待房主开始游戏…' or
      (role == 'joining' and '正在加入房间…' or '未在房间中'))
    if leaveShown ~= true then
      leaveShown = true
      setVisible(leaveBtn, true)
    end
    for i = 1, #sideButtons do
      local b = sideButtons[i]
      local on = (b.random and lab.sideRandom) or
                 ((not lab.sideRandom) and b.side == ((tonumber(lab.side) == 1) and 1 or 2))
      if sideShown[i] ~= on then
        sideShown[i] = on
        b.fill:SetRGBFromInt(on and C_ON or C_OFF)
        b.text:SetRGBFromInt(on and C_TXT_ON or C_TXT)
      end
    end

    for i = 1, 12 do
      local pl = list[i]
      if pl then
        local rc = rowCache[i]
        if not rc then rc = {} rowCache[i] = rc end
        if rc.name ~= pl.name then
          rc.name = pl.name
          rowName[i]:setText(pl.name)
        end
        local tt = (pl.team == 1) and '战术核心' or ((pl.team == 2) and '特别小组' or '未分队')
        if rc.teamTxt ~= tt then
          rc.teamTxt = tt
          rowTeam[i]:setText(tt)
        end
        local tc = (pl.team == 1) and 0xc98b45 or ((pl.team == 2) and 0x73aee0 or C_DIM)
        if rc.teamCol ~= tc then
          rc.teamCol = tc
          rowTeam[i]:SetRGBFromInt(tc)
        end
        local tag
        if pl.host then
          tag = pl.me and '房主 · 你' or '房主'
        else
          tag = pl.me and '你' or ''
        end
        if rc.tag ~= tag then
          rc.tag = tag
          rowTag[i]:setText(tag)
        end
        local tgc = pl.host and C_ON or C_DIM
        if rc.tagCol ~= tgc then
          rc.tagCol = tgc
          rowTag[i]:SetRGBFromInt(tgc)
        end
        if rowShown[i] ~= true then
          rowShown[i] = true
          setVisible(rowBoxes[i], true)
        end
      elseif rowShown[i] ~= false then
        rowShown[i] = false
        setVisible(rowBoxes[i], false)
      end
    end
  end

  local function applySideChoice(pick)
    if pick == 'random' then
      math.randomseed(os.time() + math.floor((os.clock() % 1) * 1000000))
      lab.side = (math.random(1, 2) == 1) and 1 or 2
      lab.sideRandom = true
    else
      lab.side = (tonumber(pick) == 1) and 1 or 2
      lab.sideRandom = false
    end
    if type(lab.rendererOptions) == 'table' then
      lab.rendererOptions.team_side = lab.sideRandom and 0 or lab.side
    end
    lab.pendingSettings = true
    rawset(_G, 'ProjectWZMHostTeam', lab.side)
    rawset(_G, '__labSideKeepSent', nil)
    sideAskWant, sideAskKey, sideAskN = nil, nil, 0
    menu.__labRoomSig = nil
    refresh()
  end

  local function leaveRoom()
    if leaving then return end
    leaving = true
    lab.lanRoomDismissed = true
    lab.lanRoomJoinAt = nil
    if role == 'host' then
      local f = rawget(_G, 'ProjectWZMLanStop')
      if type(f) == 'function' then pcall(f) end
    elseif role == 'guest' then
      -- guest：走已有 lanadmin 通道，不直接改 UI（native 字段由 JS 按 g_party 校验）。
      lab.lanCmdSeq = (tonumber(lab.lanCmdSeq) or 0) + 1
      lab.lanAdminCmd = tostring(lab.lanCmdSeq) .. '|lobby_leave|'
      lab.lanRoomLeavingAt = os.time()
      -- otherwzm gfx:2384-2391 / 2485-2490: guest 离开后 1s 引擎会把私人大厅重新起回来；
      -- 不补这一步主菜单就一直挂旧成员表（和 stop host 打 xstopprivatematchlobby 后同一条）。
      rawset(_G, 'ProjectWZMLanRestartPartyAt', os.time() + 1)
    end
    startShown = false
    setVisible(startBtn, false)
    pcall(function() waitLbl:setText('正在退出房间…') end)
    pcall(function() hintLine:setText('正在离开房间，请稍候…') end)
  end

  startBtn = roomButton('lanroom_start', '开 始 游 戏', 630, 282, 430, 102, function()
    local start = rawget(_G, 'ProjectWZMLanStart')
    if type(start) ~= 'function' then
      hintLine:setText('缺少开始接口，无法开局')
      return
    end
    local ms = rawget(_G, 'ProjectWZMMatchStart')
    if type(ms) == 'table' and ms.phase and ms.phase ~= 'idle' then return end
    local tm = LUI.FlowManager.GetStackTop(LUI.FlowManager.GetFlowManager(LUI.primaryRoot))
    local target = (tm and tm.menu) or menu
    local ok, res = pcall(start, target)
    if not ok then
      rawset(_G, 'ProjectWZMPageError', 'lanroom:start:' .. tostring(res))
      hintLine:setText('开始失败：' .. tostring(res):sub(1, 46))
      return
    end
    if res == false then
      hintLine:setText('开局参数无效，请返回大厅更改设置')
      return
    end
    -- 开局状态机走起后，下一拍 Lab.lanRoomTick 看到 phase~='idle' 会摘掉这层 overlay。
  end, 32, true)
  leaveBtn = roomButton('lanroom_leave', '退出房间', -720, 290, 300, 86, leaveRoom, 24, false)
  gearBtn = roomButton('lanroom_gear', '配 装', -1040, 290, 300, 86, openGear, 24, false)
  waitLbl = mkLabel(menu, '等待房主开始游戏…', 560, 302, 500, 62, 28, C_ON, LUI.Alignment.Center)
  setVisible(startBtn, false)
  setVisible(waitLbl, false)

  -- 右上角：与 PC hub「游戏设置」同一个原生 SettingsButton；退出后 MainMenu 和这层 overlay 都还在。
  roomButton('lanroom_settings', '游戏设置', 830, -443, 200, 58, openSettings, 20, false)

  -- 页面底部：你的阵营（PC UI 同款选项）＋ 随机。三态高亮由 refresh 画。
  mkLabel(menu, '你的阵营', -420, 318, 150, 44, 22, C_DIM, LUI.Alignment.Left)
  local sideOpts = { { 'random', '随 机' }, { 2, '特别小组' }, { 1, '战术核心' } }
  for i, opt in ipairs(sideOpts) do
    local choice = opt[1]
    local b, t, fill = roomButton('lanroom_side_' .. tostring(choice), opt[2],
      -255 + (i - 1) * 230, 306, 220, 84, function() applySideChoice(choice) end, 20, false)
    sideButtons[#sideButtons + 1] = { fill = fill, text = t, random = (choice == 'random'), side = choice }
  end

  refresh()
  menu.__labRoomRefresh = refresh
  return menu
end

return M
