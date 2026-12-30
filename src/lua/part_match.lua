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
