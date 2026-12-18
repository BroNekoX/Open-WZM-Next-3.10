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
local function pageScale()
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  local g = type(lab) == 'table' and lab.rendererOptions or nil
  -- 自定义缩放存百分比（ui_scale_pct）：白名单允许 50~150，平板可按屏幕自行调大/调小。
  local pct = tonumber(type(g) == 'table' and g.ui_scale_pct)
  local v = pct and (pct / 100) or (tonumber(type(g) == 'table' and g.uiScale) or 1)
  if v < 0.5 then v = 0.5 elseif v > 1.5 then v = 1.5 end
  UIK = v
end
local function px(v) return v * _1080p * UIK end

local function mkLabel(parent, v, x, y, w, h, size, color, align)
  local e = LUI.UIText.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
  e:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
  e:SetFontSize(px((size or 24) * TS))
  e:SetAlignment(align or LUI.Alignment.Center)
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

local function setVisible(e, on)
  if not e then return end
  pcall(function() e:SetVisible(on and true or false) end)
end

local function findById(root, id)
  local function rec(e, d)
    if d > 6 then return nil end
    local c = nil
    pcall(function() c = e:getFirstChild() end)
    local n = 0
    while c and n < 80 do
      n = n + 1
      local cid = nil
      pcall(function() cid = c.id end)
      if cid == id then return c end
      local r = rec(c, d + 1)
      if r then return r end
      local nx = nil
      pcall(function() nx = c:getNextSibling() end)
      c = nx
    end
    return nil
  end
  return rec(root, 1)
end

local function nativeBase(controller, title)
  local ok, nav = pcall(MenuBuilder.BuildRegisteredType, 'mobilegmsmenu', {})
  local menu
  if ok and nav then menu = nav
  else menu = MenuBuilder.BuildRegisteredType('uielement', controller or 0) menu.id = 'LabModeSelect' end
  if ok and nav then
    for _, nid in ipairs({ 'GameModeCardGrid', 'JoinWithCodeButton', 'MobileGMSSquadSizeGroup',
                           'MobileGMSGameModeDescription', 'ConfirmButton', 'TabsPlaceholder',
                           'GradientRight', 'GridFadeMask', 'MobileGenericHeader' }) do
      local e = findById(menu, nid)
      if e then pcall(function() e:RemoveFromParent() end) end
    end
    local t = findById(menu, 'MenuTitle')
    if t then pcall(function() t:setText(title) end) end
    local ic = findById(menu, 'Icon')
    if ic then pcall(function() ic:SetAlpha(0) end) end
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
local EXTRA_MAPS = { { ref = 'mp_mgl_luxury', name = '酒店' },
                     { ref = 'mp_mgl_shipment_iw9', name = '货船' } }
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
  local function notify(key, on)
    local p = paint[key]
    if not p then return end
    pcall(function()
      p.fill:SetRGBFromInt(on and C_ON or C_OFF)
      p.text:SetRGBFromInt(on and C_TXT_ON or C_TXT)
    end)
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
    paint[key] = { fill = fill, text = t }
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
      if rawget(_G, 'ProjectWZMLanRestartPartyAt') then
        rawset(_G, 'ProjectWZMLanRestartPartyAt', nil)
        if type(lab.__lanLog) == 'function' then pcall(lab.__lanLog, 'lan-restart', 'cancelled by join') end
      end
      rawset(_G, 'ProjectWZMLanHosting', false)
      lab.lanRoomDismissed = false
      lab.lanRoomJoinAt = os.time()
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

  local function commit()
    clampCounts()
    lab.pageTab       = st.tab
    lab.gameMode      = st.game
    lab.selectedMap   = st.map
    lab.mpMode        = (st.game == 'br') and 'br'
                        or ((st.mpMode ~= 'br' and st.mpMode) or (MP_MODES[1] and MP_MODES[1].ref) or 'war')
    lab.squadSize     = st.squad
    lab.botDifficulty = st.bots
    lab.thirdPerson   = st.third
    lab.side          = (tonumber(st.side) == 1) and 1 or 2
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

  -- 左栏：六个页签（地图 / 基本 / 高级 / 对局 / 加入房间 / 下载）
  -- 加到第六个后行距 100→96、按钮高 92→88，否则最后一个页签会和「完成」叠在一起。
  mkTile(menu, -1080, -445, 252, 690, C_PANEL, 0.9)
  -- 第七个页签（战区）进来后行距 96→80、按钮高 88→76，否则最后一个页签会压到「完成」上。
  local TAB_STEP = (#PAGE_TABS > 6) and 80 or 96
  local TAB_H    = (#PAGE_TABS > 6) and 76 or 88
  for i, t in ipairs(PAGE_TABS) do
    button(menu, 'ptab_' .. t[1], t[2], -1068, -437 + (i - 1) * TAB_STEP, 228, TAB_H,
      function() st.tab = t[1] commit() syncAll() end, 24)
  end
  button(menu, 'done', '完成', -1068, 145, 228, 88, function()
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
      st.game = g[1]
      if st.game == 'br' then
        if not brInfo(st.map) then st.map = BR_MAPS[1].ref end
      else
        if not isMPref(st.map) then st.map = MP_MAPS[1] and MP_MAPS[1].ref or st.map end
      end
      commit() syncAll()
    end, 24)
  end
  local modeHint = mkLabel(mapTab, '', 260, -414, 760, 44, 20, C_HINT, LUI.Alignment.Right)

  local CARD_W, CARD_H, CARD_GAP = 286, 300, 18
  local CARD_X0, CARD_Y = -780, -300
  local CARD_PAL = { 0x1f3a4d, 0x4d3320, 0x2f3d22, 0x3a2a4d, 0x4d2a33, 0x274033 }
  -- 卡片里的元素全部按「卡片中心」的偏移摆（0.5 锚点 + 绝对像素）。
  -- 引擎的 SetAnchorsAndPosition 是 (左锚, 上锚, 右锚, 下锚, 左, 上, 右, 下)，
  -- 非对称锚点 (0,1,0,1) 会被当成同一对边 → 宽 0、高为负的退化矩形：
  -- 图缩到卡片左上角一小块、文字跑到卡片上方，就是之前地图页的现象。
  local CW2, CH2 = -CARD_W / 2, -CARD_H / 2
  local cards = {}
  -- locked：未安装的经典地图。卡片照常显示（整卡不灰掉，只标「未安装」），
  -- 点它不选图，直接跳到「下载」页。
  local function mapCard(container, idx, ref, name, sub, br, locked)
    local x = CARD_X0 + (idx - 1) * (CARD_W + CARD_GAP)
    local body = LUI.UIButton.new()
    body.id = 'map_' .. ref
    body:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + CARD_W),
      px(CARD_Y + YOFF), px(CARD_Y + CARD_H + YOFF))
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
    shot:SetRGBFromInt(CARD_PAL[((idx - 1) % #CARD_PAL) + 1])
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
    badge:SetRGBFromInt(locked and C_DIM or 0xffffff)
    badge:setText(locked and '未安装' or (br and '大逃杀' or '多人'))
    body:addElement(badge)
    local nm = LUI.UIText.new()
    nm:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2 + 12), px(CW2 + CARD_W - 12), px(CH2 + 210), px(CH2 + 250))
    nm:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
    nm:SetFontSize(px(27 * TS))
    nm:SetAlignment(LUI.Alignment.Left)
    nm:SetRGBFromInt(C_TXT)
    nm:setText(name)
    body:addElement(nm)
    local sb = LUI.UIText.new()
    sb:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(CW2 + 12), px(CW2 + CARD_W - 12), px(CH2 + 250), px(CH2 + 284))
    sb:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
    sb:SetFontSize(px(18 * TS))
    sb:SetAlignment(LUI.Alignment.Left)
    sb:SetRGBFromInt(C_HINT)
    sb:setText(sub)
    body:addElement(sb)
    local on = function(state)
      pcall(function()
        bord:SetRGBFromInt(state and C_ON or C_OFF)
        nm:SetRGBFromInt(locked and C_DIM or (state and C_ON or C_TXT))
        shot:SetAlpha(locked and 0.4 or (state and 0.9 or 0.62))
      end)
    end
    body:registerEventHandler('button_action', function()
      local ok, err = pcall(function()
        if locked then
          st.tab = 'download' commit() syncAll()
        else
          st.map = ref commit() syncAll()
        end
      end)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'menu:' .. tostring(err)) end
      return true
    end)
    cards[#cards + 1] = { ref = ref, br = br, on = on }
    on(false)
    return body
  end

  local brCards, mpCards = fullscreen(), fullscreen()
  mapTab:addElement(brCards) mapTab:addElement(mpCards)
  for i, m in ipairs(BR_MAPS) do
    mapCard(brCards, i, m.ref, m.name, '大逃杀 · ' .. tostring(m.count) .. ' 人', true)
  end
  -- 多人组：4 张常驻 + 2 张经典地图。经典地图永远显示，未装的只标「未安装」，
  -- 点卡片去下载页 —— 老外是「未装的不出现」，那样玩家找不到入口。
  local mpList = {}
  for i = 1, #MP_MAPS do mpList[#mpList + 1] = { ref = MP_MAPS[i].ref, name = MP_MAPS[i].name } end
  -- 进页时刷新一次「已装」集合（lab_boot 那边是并集累积，只增不减）；否则打完一局回大厅，
  -- 页面可能还拿着上一份快照，两张移植图又显示成未安装。
  local mg = rawget(_G, '__labMergeMapPacks')
  if type(mg) == 'function' then pcall(mg) end
  -- lab.mapPacks 由 lab_boot 按 ProjectWZMOldMapsFound 生成，是「已装」的唯一真源。
  local packs = type(lab.mapPacks) == 'table' and lab.mapPacks or {}
  for i = 1, #EXTRA_MAPS do
    local e = EXTRA_MAPS[i]
    mpList[#mpList + 1] = { ref = e.ref, name = e.name, locked = not packs[e.ref] }
  end
  local mpLocked = 0
  for i = 1, #mpList do if mpList[i].locked then mpLocked = mpLocked + 1 end end
  for i, m in ipairs(mpList) do
    local sub = m.locked and '未安装 · 点卡片去下载' or ('多人 · ' .. tostring(#MP_MODES) .. ' 种玩法')
    mapCard(mpCards, i, m.ref, m.name, sub, false, m.locked)
  end
  local mapHint = mkLabel(mapTab, '', -780, 36, 1300, 40, 19, C_HINT, LUI.Alignment.Left)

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
      function() st.mpMode = ref commit() syncAll() end, 21)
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
    if st.game == 'br' then
      lab.lanHostErr = '局域网使用多人玩法，请先在「地图」页切到「多人」'
      refreshLan()
      return
    end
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
      pcall(function() n = tonumber(Lobby.GetCurrentNumLobbyMembers(0)) or 0 end)
    end
    local ds = type(LUI) == 'table' and LUI.DataSourceInGlobalModel or nil
    if type(ds) == 'table' and type(ds.new) == 'function' then
      for i = 0, math.min(n, 18) - 1 do
        local name, idx, xuid, mine, team
        pcall(function() name = ds.new('alwaysLoaded.activeParty.members.' .. i .. '.gamertag'):GetValue(0) end)
        pcall(function() idx = tonumber(ds.new('alwaysLoaded.activeParty.members.' .. i .. '.memberIndex'):GetValue(0)) end)
        pcall(function() xuid = tonumber(ds.new('alwaysLoaded.activeParty.members.' .. i .. '.xuid'):GetValue(0)) end)
        pcall(function() mine = ds.new('alwaysLoaded.activeParty.members.' .. i .. '.isMyPlayer'):GetValue(0) end)
        pcall(function() team = tonumber(ds.new('alwaysLoaded.activeParty.members.' .. i .. '.team'):GetValue(0)) end)
        name = tostring(name or ''):gsub('%(.*$', '')
        -- 32 位 xuid 是上一局留下的人机，只列真人（老外 gfx.lua:2206-2211）。
        if xuid and xuid < 4294967296 then name = '' end
        if name ~= '' and not name:find('xhash', 1, true) and name:sub(1, 1) ~= '@' then
          local meName = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
          list[#list + 1] = { name = name, host = (idx == 0), me = (mine == true) or (meName ~= '' and name == meName), idx = idx, xuid = xuid, team = team }
        end
      end
    end
    if #list == 0 then
      local nm = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
      if nm == '' and type(Lobby) == 'table' and type(Lobby.GetLobbyHostGamertag) == 'function' then
        pcall(function() nm = tostring(Lobby.GetLobbyHostGamertag(0) or '') end)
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

    joinStatus:setText(tostring(s.status or '搜索局域网 / 热点 …') .. '    类型 ' .. kind ..
      '    IP ' .. ((ip ~= '') and ip or '--') .. '    ' .. (hosting and '主机广播中' or '未在广播'))

    local servers = s.servers or {}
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

    local tgt = tostring(lab.lanTargetIp or '')
    ipVal:setText((tgt ~= '') and tgt or '(空)')
    notify('joinip', validIp(tgt))
    local p = paint['lan_p3']
    if p then p.text:setText(gatewayIp()) end

    local players = lanPlayers()
    local mapRef = lab.selectedMap
    local sn = (brInfo(mapRef) and brInfo(mapRef).name) or mapName(mapRef)
    local modeTxt = (st.game == 'br') and '大逃杀' or modeName(st.mpMode)
    local ff = tonumber(lab.friendlyBots) or tonumber(st.friendly) or 0
    local ee = tonumber(lab.enemyBots) or tonumber(st.enemy) or 0
    local sideTxt = (tonumber(lab.side) == 1) and '战术核心' or '特别小组'
    local sig = tostring(ready) .. '|' .. tostring(hosting) .. '|' .. tostring(hostFlag) .. '|' .. hostErr .. '|' ..
      ip .. '|' .. kind .. '|' .. tostring(sn) .. '|' .. tostring(modeTxt) .. '|' .. ff .. '/' .. ee .. '|' ..
      tostring(st.brCount) .. '|' .. tostring((tonumber(st.bots) or 0)) .. '|' .. sideTxt .. '|' .. tostring(#players)
    local iAmHost = false
    for i = 1, #players do
      if players[i].me and players[i].host then iAmHost = true end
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
      lanHostDetail:setText('局域网当前使用多人玩法：请先在「地图」页切到「多人」。')
    else
      lanHostDetail:setText(hosting and '其他设备可在「加入房间」搜索到本机' or '开启后请让朋友在「加入房间」搜索，或输入上方 IP')
    end
    lanRoomMap:setText('地图：' .. tostring(sn))
    lanRoomMode:setText('玩法：' .. tostring(modeTxt))
    lanRoomBots:setText('人机：我方 ' .. tostring(ff) .. ' / 敌方 ' .. tostring(ee) .. '  ·  难度 ' .. (BOT_NAMES[(tonumber(st.bots) or 0) + 1] or BOT_NAMES[1]))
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

  -- 局域网实时刷新：JS 心跳（600 ms）pcall 调这个全局；绝不重建菜单。
  rawset(_G, 'ProjectWZMLanPageTick', function()
    if type(rawget(_G, 'ProjectWZMLanState')) ~= 'table' then return end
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
  syncers[#syncers + 1] = function()
    local on = (st.tab == 'download') and (type(refreshDl) == 'function')
    if on == dlOn then return end
    dlOn = on
    if on then
      rawset(_G, 'ProjectWZMDownloadTick', function() pcall(refreshDl) end)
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
    refreshBr = M.buildBrInto(brPage, lab, function() commit() syncAll() end, -100)
  end

  -- ============================================================ 同步
  local summary = mkLabel(basic, '', -780, 380, 1700, 48, 21, C_DIM, LUI.Alignment.Left)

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
    if onBr and type(refreshBr) == 'function' then refreshBr() end
    refreshLan()
    if cur ~= 'map' then return end
    for i = 1, #GAME_MODES do notify('game_' .. GAME_MODES[i][1], st.game == GAME_MODES[i][1]) end
    local br = (st.game == 'br')
    setVisible(brCards, br)
    setVisible(mpCards, not br)
    for i = 1, #cards do
      local c = cards[i]
      c.on((c.br == br) and (st.map == c.ref))
    end
    local mn = br and (brInfo(st.map) and brInfo(st.map).name or '') or mapName(st.map)
    local modeTitle = br and '大逃杀' or '多人'
    modeHint:setText(modeTitle .. ' · ' .. tostring(br and #BR_MAPS or (#mpList - mpLocked)) .. ' 张地图')
    local tail = (mpLocked > 0) and ('      经典地图还有 ' .. mpLocked .. ' 张未安装：点卡片进「下载」页。')
      or '      经典地图已装好，可以直接选。'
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
      '  ·  ' .. (br and '大逃杀' or modeName(st.mpMode))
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
  local function rec(e, d)
    if d > (depth or 8) then return nil end
    local cid = nil pcall(function() cid = e.id end)
    if cid == id then return e end
    local c = nil pcall(function() c = e:getFirstChild() end)
    local n = 0
    while c and n < 200 do
      n = n + 1
      local r = rec(c, d + 1)
      if r then return r end
      local nx = nil pcall(function() nx = c:getNextSibling() end)
      c = nx
    end
    return nil
  end
  return rec(root, 1)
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
    t:SetRGBFromInt(C_TXT)
    t:setText(label)
    e:addElement(t)
    e:registerEventHandler('button_action', function()
      local ok, err = pcall(fn)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'dl:' .. tostring(err)) end
      return true
    end)
    p:addElement(e)
    return { fill = fill, text = t }
  end

  -- 内容区：右边主卡片是 -804..1080，这里用 -800..1000，和别的页签同一起点。
  local X0, W = -800, 1800
  local rows = {
    { name = '佛丹斯科', ref = 'mp_mgl_verdansk', note = '大逃杀大地图，走引擎 CDN 下载', size = '约 3.4 GB' },
    { name = '酒店', ref = 'mp_mgl_luxury', note = '旧版多人地图包，需要单独安装', size = '约 186 MB' },
    { name = '货船', ref = 'mp_mgl_shipment_iw9', note = '旧版多人地图包，需要单独安装', size = '约 37 MB' },
  }
  local labels, btns = {}, {}
  for i, r in ipairs(rows) do
    local y = -380 + (i - 1) * 180
    mkTile(parent, X0, y, W, 160, C_PANEL, 0.55)
    -- 地图缩略图：引擎自己的加载图，取不到就留底色
    local thumb = LUI.UIImage.new()
    thumb:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(X0 + 22), px(X0 + 282), px(y + 16 + YOFF), px(y + 144 + YOFF))
    thumb:SetRGBFromInt(0x1f3a4d)
    thumb:SetAlpha(0.8)
    parent:addElement(thumb)
    local pic = LUI.UIImage.new()
    pic:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(X0 + 22), px(X0 + 282), px(y + 16 + YOFF), px(y + 144 + YOFF))
    pcall(function()
      local mp = rawget(_G, 'MP')
      if type(mp) == 'table' and type(mp.GetLobbyMapImage) == 'function' then
        pic:setImage(RegisterMaterial(mp.GetLobbyMapImage(r.ref)))
      end
    end)
    parent:addElement(pic)
    mkLabel(parent, r.name, X0 + 320, y + 16, 420, 46, 28, C_TXT, LUI.Alignment.Left)
    mkLabel(parent, r.note, X0 + 320, y + 66, 760, 32, 18, C_HINT, LUI.Alignment.Left)
    labels[i] = mkLabel(parent, '', X0 + 320, y + 104, 760, 34, 20, C_DIM, LUI.Alignment.Left)
    local idx = i
    btns[i] = dbtn(parent, 'dl_' .. i, '请求下载', X0 + W - 300, y + 46, 300, 70, function()
      -- 经典地图走 harness 的安装器（labominstall:<ref>），佛丹斯科走引擎自己的 CDN 请求。
      if rows[idx].ref ~= 'mp_mgl_verdansk' then
        lab.pendingOldMap = rows[idx].ref
        lab.oldMapReq = rows[idx].ref
        local tick = rawget(_G, 'ProjectWZMDownloadTick')
        if type(tick) == 'function' then pcall(tick) end
        return
      end
      local req = rawget(_G, 'ProjectWZMCdnRequest')
      if type(req) == 'function' then pcall(req, rows[idx].ref) end
      local tick = rawget(_G, 'ProjectWZMDownloadTick')
      if type(tick) == 'function' then pcall(tick) end
    end, 22)
  end

  mkLabel(parent, '酒店 / 货船是旧版地图包：点「请求下载」交给安装器，装好后回大厅重进生效。',
    X0, 196, W, 34, 19, C_HINT, LUI.Alignment.Left)
  -- 安装器状态行：进度/结果由 harness 每 500 ms 推进来（_G.ProjectWZMOldMapState），
  -- 已装清单是 _G.ProjectWZMOldMapsFound。这一行既给玩家看进度，也是「推送有没有到」的唯一现场证据。
  local omLine = mkLabel(parent, '', X0, 236, W, 30, 17, C_DIM, LUI.Alignment.Left)

  local function refresh()
    local upd = rawget(_G, 'ProjectWZMCdnRefresh')
    if type(upd) == 'function' then pcall(upd) end
    local info = rawget(_G, 'ProjectWZMCdnState')
    local st = type(info) == 'table' and info or {}
    -- harness 安装器每 500 ms 推一次的状态：ref / phase(recipe|build|done|error) / pct / err
    local om = rawget(_G, 'ProjectWZMOldMapState')
    if type(om) ~= 'table' then om = nil end
    for i, r in ipairs(rows) do
      local s = st[r.ref]
      -- 经典地图不在引擎 CDN 清单里：已装与否只认 lab.mapPacks。
      local packed = type(lab.mapPacks) == 'table' and lab.mapPacks[r.ref]
      local busy = om ~= nil and om.ref == r.ref and (om.phase == 'recipe' or om.phase == 'build')
      local text, on, btn = '未安装', false, '请求下载'
      if s == 'installed' then text, on, btn = '已安装', true, '已安装'
      elseif s == 'downloading' then text, on, btn = '下载中', false, '下载中'
      elseif s == 'pending' then text, on, btn = '等待下载', false, '等待中'
      elseif packed then
        text, on, btn = '已安装', true, '已安装'
        if lab.oldMapReq == r.ref then lab.oldMapReq = nil end
      elseif busy then
        text, btn = string.format('安装中 %d%%', tonumber(om.pct) or 0), '安装中'
      elseif om ~= nil and om.ref == r.ref and om.phase == 'error' then
        text, btn = '安装失败：' .. tostring(om.err or ''):sub(1, 36), '重试'
        if lab.oldMapReq == r.ref then lab.oldMapReq = nil end
      elseif om ~= nil and om.ref == r.ref and om.phase == 'done' then
        text, on, btn = '已安装（重进游戏生效）', true, '已安装'
      elseif lab.oldMapReq == r.ref then text, btn = '安装中…', '安装中'
      elseif r.ref ~= 'mp_mgl_verdansk' then text, btn = '未安装', '请求下载'
      end
      labels[i]:setText(text .. '    ·    ' .. r.size)
      labels[i]:SetRGBFromInt(on and C_ON or C_DIM)
      btns[i].text:setText(btn)
      pcall(function() btns[i].fill:SetRGBFromInt(on and C_ON or C_OFF) end)
    end
    do
      local found = rawget(_G, 'ProjectWZMOldMapsFound')
      local n = type(found) == 'table' and #found or -1
      local om = rawget(_G, 'ProjectWZMOldMapState')
      local ph = type(om) == 'table' and tostring(om.phase or '') or ''
      local pct = type(om) == 'table' and (tonumber(om.pct) or 0) or 0
      local s2 = '安装器：' .. (ph == '' and '未启动' or (ph .. ' ' .. pct .. '%'))
      s2 = s2 .. '　已装 ' .. tostring(n) .. ' 张'
      if type(om) == 'table' and tostring(om.err or '') ~= '' then s2 = s2 .. '　错误：' .. tostring(om.err):sub(1, 40) end
      omLine:setText(s2)
    end
  end
  return refresh
end
M.buildDownloadInto = buildDownloadInto

return M
