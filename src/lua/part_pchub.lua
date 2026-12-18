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
-- deps 契约见 docs/reverse/PC-HUB-CONTRACT.md。deps 缺动作时按钮**不做静默 no-op**：
-- 底部提示行显示「未接线: <动作>」，同时写 ProjectWZMPageError 供日志抓。
-- ============================================================================

local PH = { cur = nil, ticks = 0, opData = {} }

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
-- 老外 tab 宽度 = 34 + 16 × 英文标签长度：PLAY 4 / WEAPONS 7 / OPERATORS 9 / BARRACKS 8。
-- 汉化后保持原文宽度（只换字，不动位置）。
PH.TABW    = { 98, 146, 178, 162 }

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
  -- 手柄导航接线点（老外 G.navAdd）：lead 在 lab_boot 里 rawset 这个全局即可，
  -- 不接也能用触摸 / 鼠标。名字不带 __lab / ProjectWZM 前缀，契约测试要求的「先写后读」不适用。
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

function PH.unpin(w)
  if not w or not w._pchubPin then return end
  local a = w._pchubA0
  w._pchubPin = nil
  w._pchubA0 = nil
  -- 还原顺序：先让 SetAlpha 回到原函数（_pchubPin 已清），再给回 alpha
  pcall(w.SetAlpha, w, a == nil and 1 or a)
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

-- 老外 G.pcHubHide（2266-2271）：原生 hub 的 11 项，缺一项不影响后面的
-- （老外用 ws 表 + 下标循环，ipairs 碰上 nil 会把后面全跳过）。
function PH.hubHide(menu, deps)
  local L = menu and menu.MobileMainHubLayout
  if not L and not menu then return 0 end
  local ws = {}
  local function add(w) if w then ws[#ws + 1] = w end end
  add(L and L.MobilePlayPanel)
  add(L and L.MobileMainHubBottomLeftMenuStack)
  add(L and L.HeaderRight)
  add(L and L.HeaderLeft)
  add(L and L.TopoSeasonHeader)
  add(L and L.MatchSummaryBtn)
  add(L and L.SeasonGlow)
  add(L and L.Glow)
  add(L and L.MatchmakingBanner)
  add(menu and menu.MobileEventCountdownPanel)
  add(menu and menu.PleaseWait)
  for i = 1, #ws do PH.hideKeep(ws[i], 'pchub') end
  return #ws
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
  PH.hint(st, '未接线: ' .. tostring(what) .. '（见 docs/reverse/PC-HUB-CONTRACT.md）')
end

function PH.hint(st, msg)
  st.hint = msg
  if st.hintEl then pcall(function() st.hintEl:setText(msg) end) end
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

function PH.summary(st)
  local lab = st.deps.lab
  if type(lab) ~= 'table' then return '', '', '' end
  local ref = lab.selectedMap or ''
  local mapName = ref ~= '' and ref or '未 选 地 图'
  for _, m in ipairs(rawget(_G, 'ProjectWZMMPMaps') or {}) do
    if m.ref == ref then mapName = m.name end
  end
  for _, m in ipairs(BR_MAPS or {}) do
    if m.ref == ref then mapName = m.name end
  end
  local mode, bots
  if PH.isMPMap(ref) then
    mode = '团队死斗'
    local ffa = false
    for _, m in ipairs(rawget(_G, 'ProjectWZMMPModes') or {}) do
      if m.ref == lab.mpMode then
        mode = m.name
        ffa = m.ffa and true or false
      end
    end
    local a = tonumber(lab.botsAllies) or tonumber(rawget(_G, 'ProjectWZMFriendlyBots'))
    local o = tonumber(lab.botsOpponents) or tonumber(rawget(_G, 'ProjectWZMEnemyBots'))
    if not a or not o then
      local b = type(lab.botsMP) == 'number' and lab.botsMP or 11
      a = math.floor(b / 2)
      o = b - a
    end
    local d = PH.diff(lab.botDifficultyOpponents or lab.botDifficulty)
    local sd = PH.side(st)
    if ffa then
      bots = (a + o) .. ' 人机  |  ' .. d
    else
      bots = PH.sidename(sd) .. ' ' .. a .. '  vs  ' .. PH.sidename(1 - sd) .. ' ' .. o .. '  |  ' .. d
    end
  else
    local sq = tonumber(lab.squadSize) or 2
    mode = ({ [1] = '大逃杀 · 单人', [2] = '大逃杀 · 双人', [3] = '大逃杀 · 三人', [4] = '大逃杀 · 四人' })[sq] or '大逃杀'
    local b = ref == 'mp_mgl_verdansk' and lab.botsVerdansk or lab.botsRebirth
    if type(b) ~= 'number' then b = 31 end
    bots = b .. ' 人机  |  ' .. PH.diff(lab.brDifficulty)
    local res = rawget(_G, 'ProjectWZMBRResurgence') or {}
    if (tonumber(lab.brResurgence) or 1) ~= 0 and res[ref] then
      mode = mode:gsub('大逃杀', '大逃杀 · 复苏')
    end
  end
  return tostring(mapName or ''), tostring(mode or ''), tostring(bots or '')
end

-- 老外 rulesSummary（1475-1482）：本包的规则在 lab.matchRules（lab_page 的摘要同源）
function PH.rules(st)
  local lab = st.deps.lab
  local r = type(lab) == 'table' and lab.matchRules or nil
  if type(r) ~= 'table' then return '默 认 规 则' end
  local parts = {}
  local m = tonumber(r.minutes)
  if m and m > 0 then parts[#parts + 1] = '时长 ' .. m .. ' 分' end
  local s = tonumber(r.score)
  if s and s > 0 then parts[#parts + 1] = '分数 ' .. s end
  local sp = tonumber(r.spawn)
  if sp then parts[#parts + 1] = '重生 ' .. sp .. ' 秒' end
  if #parts == 0 then return '默 认 规 则' end
  local t = table.concat(parts, '，')
  if #t > 60 then
    local i = 59
    while i > 1 do
      local b = t:byte(i)
      if b and b >= 0x80 and b < 0xC0 then i = i - 1 else break end
    end
    t = t:sub(1, i - 1) .. '…'
  end
  return t
end

function PH.name(st)
  local d = st.deps
  local nm
  if type(d.name) == 'function' then
    local ok, v = pcall(d.name)
    if ok and type(v) == 'string' then nm = v end
  end
  if nm == nil or nm == '' then
    -- 引擎 API：离线档案里可能没有，原文也是 pcall（gfx:2568）
    pcall(function()
      local g = tostring(Lobby.GetLobbyHostGamertag(0) or '')
      if not g:find('xhash', 1, true) and g:sub(1, 1) ~= '@' then
        nm = g:gsub('%(.*$', '')
      end
    end)
  end
  if nm == nil or nm == '' then nm = '玩家' end
  return tostring(nm)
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
  local sref
  pcall(function() sref = O.GetEquippedItemForLootType(0, ref, 8) end)
  local ok3, sk = pcall(O.GetSkinsTableForOperator, op)
  for _, s in ipairs((ok3 and sk) or {}) do
    if (s.ref == sref or tostring(s.lootIndex) == tostring(sref))
       and type(s.lootImage) == 'string' and s.lootImage:find('_portrait$') then
      return (s.lootImage:gsub('_portrait$', '_torso'))
    end
  end
  return op.torsoImage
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

function PH.sectionText(st)
  local s = PH.section(st)
  if s == 'wz' then return 'WZM  |  大逃杀  >' end
  if s == 'mp' then return 'WZM  |  多人对战  >' end
  return 'WZM  |  选择模式  >'
end

-- 老外 pcSideUpdate（1833-1849）
function PH.drawSide(st)
  local el = st.sideEl
  if not el then return end
  local s = PH.side(st)
  for k = 0, 1 do
    local e = el[k]
    if e then
      pcall(e.f.SetRGBFromInt, e.f, k == s and PH.ACCENT or PH.PANEL)
      pcall(e.t.SetRGBFromInt, e.t, k == s and PH.DARK or PH.GREY)
    end
  end
  local wz = PH.section(st) == 'wz'      -- [section] 战区侧只有一个干员：阵营卡隐藏
  for k = 0, 1 do
    local e = el[k]
    if e then
      pcall(e.f.SetAlpha, e.f, wz and 0 or 0.95)
      pcall(e.t.SetAlpha, e.t, wz and 0 or 1)
    end
  end
  if st.sideLbl then pcall(st.sideLbl.SetAlpha, st.sideLbl, wz and 0 or 1) end
  if st.sideHint then
    pcall(function() st.sideHint:setText(PH.android(st) and '点按切换' or 'X / T  切换') end)
    pcall(st.sideHint.SetAlpha, st.sideHint, wz and 0 or 1)
  end
  st.sideShown = s
  st.sideSec = PH.section(st) or ''
end

-- ---------------------------------------------------------------- 大厅列表（LOBBY）
function PH.lobby(st)
  local d = st.deps
  local list
  if type(d.lobby) == 'function' then
    local ok, v = pcall(d.lobby)
    if ok and type(v) == 'table' then list = v end
  end
  if not list or #list == 0 then
    list = { { name = PH.name(st), host = false, me = true, side = PH.side(st) } }
  end
  return list
end

function PH.guest(st)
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
function PH.drawLobby(st)
  local h = st.lobbyHolder
  if not h then return end
  local list = PH.lobby(st)
  local sig = #list .. ':'
  for _, m in ipairs(list) do
    sig = sig .. tostring(m.name) .. (m.host and '*' or '') .. tostring(m.side) .. '|'
  end
  if sig == st.lobbySig then return end
  st.lobbySig = sig
  local c = h:getFirstChild()
  while c do
    local nx = c:getNextSibling()
    pcall(function() c:RemoveFromParent() end)
    c = nx
  end
  local wz = PH.section(st) == 'wz'
  PH.text(h, '大 厅', 480, -295, 300, 30, 22, PH.GREY)
  PH.text(h, #list .. ' 人', 630, -295, 300, 30, 22, PH.GREY)
  for i, m in ipairs(list) do
    local y = -258 + (i - 1) * 58
    PH.rect(h, 480, y, 450, 52, PH.PANEL, 0.88)
    if m.host and #list > 1 then PH.rect(h, 480, y, 6, 52, PH.ACCENT, 1) end
    PH.text(h, string.upper(tostring(m.name or '')), 500, y + 10, 235, 32, 26)
    local sd = (tonumber(m.side) == 1) and 1 or 0
    if m.side ~= nil and not wz then
      PH.colored(PH.text(h, PH.sidename(sd), 740, y + 14, 95, 26, 18), PH.SIDECOL[sd])
    end
    if m.host and #list > 1 then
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

function PH.elapsed(st)
  local sc = st.sc
  if not sc then return 0 end
  local t = PH.now()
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

function PH.startLook(st)
  local sc = st.sc
  if sc then
    return PH.SC_GREY, '取 消', sc.canCancel and 0xFFFFFF or 0x8C8C8C,
           sc.label .. '  ' .. PH.clock(PH.elapsed(st)), PH.HILITE
  end
  if st.waitHost then
    return PH.SC_WAIT, '等 待 房 主', 0xAAAAAA, '房主: ' .. tostring(st.waitHost), 0x8C8C8C
  end
  return nil
end

-- 老外 scDraw（2339-2352）
function PH.startDraw(st)
  local el = st.startEl
  if not el then return end
  local fill, big, bigC, line, lineC = PH.startLook(st)
  local sig = tostring(fill) .. '|' .. tostring(big) .. '|' .. tostring(bigC) .. '|' .. tostring(line)
  if el.sig == sig then return end
  el.sig = sig
  pcall(el.f.SetRGBFromInt, el.f, fill or PH.ACCENT)
  pcall(el.t.SetRGBFromInt, el.t, bigC or PH.DARK)
  if el.s then
    pcall(function() el.t:setText(big or '开 始 对 局') end)
    pcall(function() el.s:setText(line or '离线  |  带人机') end)
    pcall(el.s.SetRGBFromInt, el.s, lineC or PH.SUB)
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
  if ph and ph.started then
    label = '载入地图: ' .. tostring(sc.map or '?')
    can = false
  elseif p == 'hosting' then
    label = '准备大厅'
  elseif p == 'loading' then
    label = '载入地图: ' .. tostring(sc.map or '?')
  elseif p == 'idle' then
    PH.startEnd(st, '失败', '开局回到空闲状态')
    return
  else
    label = '创建对局'
  end
  if label ~= sc.label then
    sc.label = label
    sc.tLabel = PH.elapsed(st)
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
  if PH.elapsed(st) - (sc.tLabel or 0) >= limit then
    if type(d.cancelStart) == 'function' then pcall(d.cancelStart) end
    PH.startEnd(st, '失败', '超过 ' .. limit .. ' 秒没有进展：' .. label)
    return
  end
  PH.startDraw(st)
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
  -- 背景图 / 干员半身像（老外 2513-2516）
  if st.bg then
    local a = PH.menuBg(st) and 1 or 0
    if st.bgA ~= a then
      st.bgA = a
      pcall(st.bg.SetAlpha, st.bg, a)
      if st.torso then pcall(st.torso.SetAlpha, st.torso, a) end
    end
  end
  if st.torso and st.bgA == 1 and PH.ticks % 5 == 0 then
    local m = PH.torsoName(st.deps.lab, PH.side(st))
    if m and m ~= st.torsoM then
      st.torsoM = m
      pcall(function() st.torso:setImage(RegisterMaterial(m)) end)
    end
  end
  -- 左列摘要（老外 2517-2518）
  local m1, m2, m3 = PH.summary(st)
  local r4 = PH.guest(st) and '由 房 主 设 定' or PH.rules(st)
  if m1 ~= st.lastMap then st.lastMap = m1 if st.mapText then pcall(function() st.mapText:setText(m1) end) end end
  if m2 ~= st.lastMode then st.lastMode = m2 if st.modeText then pcall(function() st.modeText:setText(m2) end) end end
  if m3 ~= st.lastBots then st.lastBots = m3 if st.botsText then pcall(function() st.botsText:setText(m3) end) end end
  if r4 ~= st.lastRules then st.lastRules = r4 if st.rulesText then pcall(function() st.rulesText:setText(r4) end) end end
  -- 小标题：客人的大厅由房主设定（老外 pcPlayHdrV）
  local hdr = PH.guest(st) and '由 房 主 设 定' or '多 人 对 战'
  if hdr ~= st.hdrText then st.hdrText = hdr if st.hdrEl then pcall(function() st.hdrEl:setText(hdr) end) end end
  -- 地图图（老外 2519-2524）
  local ref = st.deps.lab and st.deps.lab.selectedMap
  if ref and ref ~= st.mapRef then
    st.mapRef = ref
    PH.setMapImage(st, ref)
  end
  -- 玩家名（老外 2525）
  local nm = string.upper(PH.name(st))
  if nm ~= st.nameLast then st.nameLast = nm if st.nameText then pcall(function() st.nameText:setText(nm) end) end end
  -- 分区标题（老外 2528-2529）
  local sl = PH.sectionText(st)
  if sl ~= st.secLast then st.secLast = sl if st.secText then pcall(function() st.secText:setText(sl) end) end end
  -- 每次启动只问一次分区（老外 2530-2532）：deps.needSection() 为真时开一次
  if not st.secAsked and type(st.deps.needSection) == 'function' then
    local ok, need = pcall(st.deps.needSection)
    if ok and need then
      st.secAsked = true
      PH.act(st, 'openSection')
    end
  end
  -- 阵营卡（老外 2533）
  if st.sideShown ~= PH.side(st) or st.sideSec ~= (PH.section(st) or '') then
    PH.drawSide(st)
  end
  if PH.ticks % 5 == 0 then PH.drawLobby(st) end
  PH.startTick(st)
  return true
end

function PH.setMapImage(st, ref)
  local h = st.mapHolder
  if not h then return end
  local c = h:getFirstChild()
  while c do
    local nx = c:getNextSibling()
    pcall(function() c:RemoveFromParent() end)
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
  PH.rect(o, -1200, -455, 2400, 2, PH.SUB, 1)
  st.secText = PH.text(o, PH.sectionText(st), -930, -512, 420, 30, 24)
  st.secLast = PH.sectionText(st)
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
  st.nameText = PH.text(o, string.upper(PH.name(st)), 530, -514, 400, 34, 26)
  st.nameLast = string.upper(PH.name(st))

  -- 左下：SETTINGS / GRAPHICS(Android) · PC SETTINGS / F10（老外 2572-2575）
  PH.rect(o, -930, 400, 236, 70, PH.PANEL, 0.92)
  PH.text(o, '游戏设置', -930, 418, 236, 32, 26)
  PH.hit(o, 'WZMPcSettings', -930, 400, 236, 70, function() PH.act(st, 'openNativeSettings', 'settings') end)
  PH.rect(o, -686, 400, 236, 70, PH.PANEL, 0.92)
  PH.text(o, PH.android(st) and '高级选项' or 'PC 设 置', -686, 410, 236, 30, 24)
  PH.text(o, PH.android(st) and '' or 'F10', -686, 440, 236, 22, 17, PH.GREY)   -- 原文：Android 没有这一行
  PH.hit(o, 'WZMPcGraphics', -686, 400, 236, 70, function() PH.act(st, 'openCfg') end)

  -- 左列：小标题 + 地图卡 + 模式 / 人机 / 规则 / 配装 / 在线（老外 2577-2604）
  st.hdrEl = PH.text(o, '多 人 对 战', -930, -415, 480, 30, 22, PH.GREY)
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

  PH.rect(o, -930, 190, 480, 80, PH.PANEL, 0.92)
  PH.rect(o, -930, 190, 6, 80, PH.ACCENT, 1)
  PH.text(o, '在 线', -905, 198, 440, 36, 30)
  PH.text(o, '创建大厅，或按 IP 加入', -905, 238, 440, 22, 17, PH.GREY)
  PH.hit(o, 'WZMPcLan', -930, 190, 480, 80, function() PH.act(st, 'openLan', 'lan') end)

  -- START MATCH（老外 2605-2636）
  st.startEl = {
    f = PH.rect(o, -930, 280, 480, 110, PH.ACCENT, 1),
    t = PH.text(o, '开 始 对 局', -930, 298, 480, 50, 46, PH.DARK),
    s = PH.text(o, '离线  |  带人机', -930, 352, 480, 26, 20, PH.SUB),
  }
  PH.hit(o, 'WZMPcStart', -930, 280, 480, 110, function() PH.startPress(st) end)

  -- 右上阵营卡（老外 2637-2647）
  st.sideLbl = PH.text(o, '你 的 阵 营', 480, -420, 250, 26, 20, PH.GREY)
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
  st.lobbySig = nil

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
  if not st then return end
  st.sc = nil
  -- 换了菜单 = 旧树已经被引擎销毁：只丢引用，绝不碰旧控件（SetAlpha 对已释放元素是原生空指针）
  if menu ~= nil and st.menu ~= menu then return end
  local o = st.root
  if o then pcall(function() o:RemoveFromParent() end) end
  local L = st.menu and st.menu.MobileMainHubLayout
  local ws = {}
  local function add(w) if w then ws[#ws + 1] = w end end
  add(L and L.MobilePlayPanel)
  add(L and L.MobileMainHubBottomLeftMenuStack)
  add(L and L.HeaderRight)
  add(L and L.HeaderLeft)
  add(L and L.TopoSeasonHeader)
  add(L and L.MatchSummaryBtn)
  add(L and L.SeasonGlow)
  add(L and L.Glow)
  add(L and L.MatchmakingBanner)
  add(st.menu and st.menu.MobileEventCountdownPanel)
  add(st.menu and st.menu.PleaseWait)
  for i = 1, #ws do PH.unpin(ws[i]) end
end

-- ============================================================================
-- 导出（M 是本 chunk 的模块表；lab_boot 通过 ProjectWZMPageModule 调这些）
-- ============================================================================
M.buildHubPC = PH.build
M.pcHubTick = PH.tick
M.pcHubHide = PH.hubHide
M.partHidePcWidgets = PH.hubHide
M.hidePcWidgets = PH.hubHide
M.pcUnhub = function(menu) return PH.unhub(menu) end
M.pcTorsoName = PH.torsoName
M.pcSideUpdate = function() local st = PH.cur if st then PH.drawSide(st) end end
M.pcLobbyUpdate = function() local st = PH.cur if st then st.lobbySig = nil PH.drawLobby(st) end end
M.pcHubStart = function() local st = PH.cur if st then PH.startPress(st) end end
M.pcHubCancel = function() local st = PH.cur if st then PH.cancel(st, '取消') end end
M.pcHubTab = function(n)
  local st = PH.cur
  if not st or not st.tabActs then return end
  local a = st.tabActs[n]
  if a then a() end
end
M.pcHubSide = function(s) local st = PH.cur if st then PH.sideSet(st, s) end end
M.pcHubSideToggle = function() local st = PH.cur if st then PH.sideSet(st, 1 - PH.side(st)) end end
