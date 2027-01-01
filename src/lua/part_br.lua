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
--       在 parent 里画「战区」子页：左列 2 行 / 右列 5 行，行距 88（硬约束）。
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
  { key = 'brCounts', cn = '总人数', evidence = 'static',
    write = 'assignBrBots：按总人数扣除真人后写入 Lobby.BotTeams.FFA',
    range = '佛丹斯科 32 / 48 / 64 / 96；重生岛 32 / 48',
    note = '总人数由基本页按地图保存，不能分别写入友军和敌军。' },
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
  if lab.brMap ~= 'mp_mgl_escape4' and lab.brMap ~= 'mp_mgl_verdansk' then
    lab.brMap = (lab.selectedMap == 'mp_mgl_verdansk') and 'mp_mgl_verdansk' or 'mp_mgl_escape4'
  end
  lab.brDifficulty = partBrClamp(lab.brDifficulty, 0, 3)
  if lab.brSpawn ~= 'ground' and lab.brSpawn ~= 'air' then lab.brSpawn = 'air' end
  if lab.brPlane == nil then lab.brPlane = 0 end
  if lab.brLootTable ~= 'horizontal' and lab.brLootTable ~= 'resurgence_mgl' then
    lab.brLootTable = 'auto'
  end
  if lab.brAirdrop ~= 'low' and lab.brAirdrop ~= 'high' then lab.brAirdrop = 'std' end
  if lab.brCircle ~= 'slow' and lab.brCircle ~= 'fast' then lab.brCircle = 'std' end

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
          if getv() == o.val then return end
          setv(o.val)
          commit()
          repaint()
        end, 19)
    end
    refreshers[#refreshers + 1] = repaint
  end

  local y = Y0
  pickRow('brdiff', X_L, y, '人机难度', {
    { val = 0, cn = '新兵' }, { val = 1, cn = '普通' },
    { val = 2, cn = '老兵' }, { val = 3, cn = '战神' },
  }, function() return lab.brDifficulty end, function(v) lab.brDifficulty = partBrClamp(v, 0, 3) end)
  y = y + STEP
  pickRow('brmap', X_L, y, '玩法 / 地图', {
    { val = 'mp_mgl_escape4', cn = '重生岛' }, { val = 'mp_mgl_verdansk', cn = '佛丹斯科' },
  }, function() return lab.brMap end, function(v) lab.brMap = v end)
  mkLabel(parent, '总人数包含真人，开局时自动用人机补足空位。',
    X_L, y + STEP, LBL_W + BTN_A, 34, 18, C_HINT, LUI.Alignment.Left)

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
  mkLabel(parent, '空投频率和安全区收缩只保存设置，暂不影响对局。',
    X_R, yRightEnd, LBL_W + BTN_A, 30, 16, C_HINT, LUI.Alignment.Left)

  -- 中缝：一条竖线，把两列分开（纯装饰，不参与点击）。
  mkTile(parent, 135, Y0 - 4, 2, 5 * STEP + 8, C_OFF, 0.45)

  -- ---- 外部刷新入口（页面切回来 / 别的子页改了人数时调一次） ----
  local function refresh()
    for i = 1, #refreshers do refreshers[i]() end
  end
  refresh()
  return refresh
end

M.buildBrInto = buildBrInto
M.brWritePlan = partBrWritePlan
