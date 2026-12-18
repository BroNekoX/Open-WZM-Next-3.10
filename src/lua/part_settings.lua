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
    { key = 'frame_gen', label = '帧生成', def = 0, lock = '需引擎支持', opts = { { 0, '关' }, { 1, '开（游戏半帧）' } } },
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
    { key = 'uiScale', label = '界面缩放', def = 1, note = '只缩放本改造包的页面；重开本页生效',
      opts = { { 0.8, '80%' }, { 0.84, '84%' }, { 0.88, '88%' }, { 0.92, '92%' }, { 0.96, '96%' }, { 1, '100%' } } },
    -- 自定义界面缩放：不是分段档，右侧是自绘的「－ 数值 ＋」三按钮（setvScaleRow）。
    -- 5% 一步、50%~150%，写同一个 gfx.uiScale；点中间数字恢复 100%。
    { key = 'uiScale', label = '自定义界面缩放', def = 1, scale = true,
      note = '－/＋ 以 5% 步进（50%~150%）；点中间数字恢复 100%' },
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
    { key = 'shader_quality', label = '着色器质量', def = -1, note = '重启后生效', opts = { { -1, '游戏默认' }, { 0, '默认' }, { 1, '中' }, { 2, '低' } } },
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
-- overlay 铺满整屏，坐标按整屏 1080p 摆；不能用 mkTile/mkLabel 的 YOFF=+72（那是给原生菜单
-- 内容区让标题栏的），所以这里用不带偏移的 setvRect/setvText。
local function setvRect(parent, x, y, w, h, color, alpha)
  local e = LUI.UIImage.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  e:SetRGBFromInt(color)
  e:SetAlpha(alpha or 1)
  parent:addElement(e)
  return e
end
local function setvText(parent, v, x, y, w, h, size, color, align)
  local e = LUI.UIText.new()
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  e:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
  e:SetFontSize(px((size or 21) * TS))
  e:SetAlignment(align or LUI.Alignment.Center)
  e:SetRGBFromInt(color or C_TXT)
  e:setText(v)
  parent:addElement(e)
  return e
end
-- 全页只有分段按钮这一种控件（老外如此）：选中金底深字，未选深灰底白字。回调必须 pcall ——
-- UI 事件里抛错会打断引擎输入泵；错误记进 ProjectWZMPageError 留证据。
local function setvBtn(parent, id, label, x, y, w, h, fn, size, locked, voff)
  local e = LUI.UIButton.new()
  e.id = id
  e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
  local fill = LUI.UIImage.new()
  fill:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  fill:SetRGBFromInt(C_OFF)
  if locked then fill:SetAlpha(0.55) end
  e:addElement(fill)
  -- 引擎的 UIText 放在这个尺寸的按钮里会贴上沿：整体下移 12px 才是视觉居中。
  -- voff 只给 56px 的键位行用（行矮时 12px 偏低），其它调用点保持原值。
  local t = setvText(e, label, -w / 2, -h / 2 + (voff or 12), w, h, size, locked and C_HINT or C_TXT)
  if fn then
    e:registerEventHandler('button_action', function()
      local ok, err = pcall(fn)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'settings:' .. tostring(err)) end
      return true
    end)
  end
  parent:addElement(e)
  setvPaint[id] = { fill = fill, txt = t, locked = locked and true or false }
  return e
end
-- 元素可能已被引擎回收（菜单重建过），所以和 lab_page 一样走 pcall。
local function setvPaintBtn(id, on)
  local p = setvPaint[id]
  if not p then return end
  pcall(function()
    p.fill:SetRGBFromInt(on and C_ON or C_OFF)
    p.txt:SetRGBFromInt(on and C_TXT_ON or (p.locked and C_HINT or C_TXT))
  end)
end
-- 老外的同值判断：数字按容差，字符串按字面。
local function setvSame(a, b)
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
  local ck = initName .. '|' .. hex
  local hit = setvGameNameCache[ck]
  if hit ~= nil then return hit or nil end
  local OP = rawget(_G, 'OPTIONS')
  local fn = type(OP) == 'table' and OP[initName] or nil
  -- OPTIONS 还没就绪时不缓存失败：等下一拍/下一次调用再解析。
  if type(fn) ~= 'function' then return nil end
  local name = setvConstOf(fn, hex)
  setvGameNameCache[ck] = name or false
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
  -- 遮罩铺满整屏；页面自己不挂 button_action，所以点空白处不关闭（防误触）。
  local bg = LUI.UIImage.new()
  bg:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  bg:SetRGBFromInt(0)
  bg:SetAlpha(0.9)
  ov:addElement(bg)
  setvRect(ov, -1060, -500, 2120, 1000, C_PANEL, 0.97)
  setvText(ov, '设置', -730, -488, 400, 56, 32, C_TXT, LUI.Alignment.Left)
  setvText(ov, 'WZM Next Project · 点选即保存；画质项由后端统一应用', -730, -438, 1000, 28, 16, C_HINT, LUI.Alignment.Left)
  setvBtn(ov, 'setv_x', 'X', 978, -486, 66, 66, setvClose, 26)
  setvBtn(ov, 'setv_done', '完成', -1040, 392, 250, 84, setvClose, 29)
  setvRect(ov, -782, -470, 2, 930, C_OFF, 0.9)
  local containers, allRows, setvScaleTexts = {}, {}, {}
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
      local idx = gfx['i_' .. row.key]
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
      if t then t:setText(tostring(setvPct(gfx[row.key])) .. '%') end
      return
    end
    if row.num then
      local t = setvStepTexts[row]
      if t then pcall(function() t:setText(setvStepText(row, gfx[row.key])) end) end
      return
    end
    local cur = setvVal(row)
    for j = 1, #row.opts do
      setvPaintBtn('setv_' .. row.key .. '_' .. j, setvSame(cur, row.opts[j][1]))
    end
  end
  -- 同一个键可能有两行（界面缩放的六档快捷值 + 自定义行），点任一行都要同步另一行。
  local function setvPaintKey(key)
    for i = 1, #allRows do
      if allRows[i].key == key then setvPaintRow(allRows[i]) end
    end
  end
  local function setvApply(row, value)
    -- 唯一真源：rendererOptions[key]（+ i_<key> 序号，字符串档用）。置 pendingSettings 后，
    -- 泵把整份 gfx 交给 harness：12 项注册表键由 graphics-runtime 消费；game_* / renderPct /
    -- tex / FOV 在下面按各自已对齐的通道即时应用。
    gfx[row.key] = value
    if row.key == 'uiScale' then gfx.ui_scale_pct = math.floor((tonumber(value) or 1) * 100 + 0.5) end
    if row.alias then gfx[row.alias] = value end
    if row.opts then
      for j = 1, #row.opts do
        if setvSame(row.opts[j][1], value) then gfx['i_' .. row.key] = j break end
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
  end
  -- 行高：默认 84/76（beta8 手感）；10 行以上按行数压缩，保证最后一行和注释都留在面板内。
  -- 显示页并入「界面」后 7 行（84/76，末行下沿 y=188），离页脚 y=392 还有余量；
  -- 细节页 10 行（76/66）；以后加行会自动再压，不低于 56px（上游 21 行的页签压到 37px，
  -- 56px 在 1080p 基准下仍能稳定点中）。
  local function setvMetrics(n)
    if n >= 10 then
      local step = math.min(76, math.floor(872 / n))
      if step < 56 then step = 56 end
      local bh = step - 10
      return step, bh, math.max(28, bh - 26), (n >= 12) and 13 or 14
    end
    return 84, 76, 42, 15
  end
  -- 一行 = 左边选项名（+行下小字）+ 右边一整条分段按钮。
  local function setvRow(parent, row, y, bh, noteY, noteSize)
    local locked = row.lock ~= nil
    setvText(parent, row.label, -730, y + 4, 300, 36, 22, locked and C_HINT or C_DIM, LUI.Alignment.Left)
    local note = row.lock or row.note
    if note then setvText(parent, note, -730, y + (noteY or 42), 320, 26, noteSize or 15, C_HINT, LUI.Alignment.Left) end
    local n, gap, x0, total = #row.opts, 8, -400, 1430
    local w = math.floor((total - gap * (n - 1)) / n)
    local fs = (n > 6) and 18 or 21
    local h = bh or 76
    for i = 1, n do
      local opt, key = row.opts[i], 'setv_' .. row.key .. '_' .. i
      local x = x0 + (i - 1) * (w + gap)
      if locked then
        setvBtn(parent, key, opt[2], x, y, w, h, nil, fs, true)
      else
        setvBtn(parent, key, opt[2], x, y, w, h, function() setvApply(row, opt[1]) end, fs)
      end
    end
    allRows[#allRows + 1] = row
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
    gfx['i_' .. row.key] = nil
    for i = 1, #allRows do
      local r = allRows[i]
      if r.key == row.key and r.opts then
        for j = 1, #r.opts do
          if setvSame(r.opts[j][1], v) then gfx['i_' .. row.key] = j break end
        end
      end
    end
    lab.pendingSettings = true
    setvPaintKey(row.key)
  end
  local function setvScaleRow(parent, row, y, bh, noteY, noteSize)
    setvText(parent, row.label, -730, y + 4, 300, 36, 22, C_DIM, LUI.Alignment.Left)
    if row.note then setvText(parent, row.note, -730, y + (noteY or 42), 320, 26, noteSize or 15, C_HINT, LUI.Alignment.Left) end
    local h = bh or 76
    local bw, vw, gap = 160, 280, 10
    local x0 = 1030 - (bw * 2 + vw + gap * 2)
    setvBtn(parent, 'setv_' .. row.key .. '_dec', '－', x0, y, bw, h, function()
      setvScaleSet(row, setvPct(gfx[row.key]) - STG_SCALE_STEP)
    end, 26)
    setvBtn(parent, 'setv_' .. row.key .. '_val', tostring(setvPct(gfx[row.key])) .. '%', x0 + bw + gap, y, vw, h, function()
      setvScaleSet(row, 100)
    end, 24)
    setvScaleTexts[row] = setvPaint['setv_' .. row.key .. '_val'].txt
    setvBtn(parent, 'setv_' .. row.key .. '_inc', '＋', x0 + bw + vw + gap * 2, y, bw, h, function()
      setvScaleSet(row, setvPct(gfx[row.key]) + STG_SCALE_STEP)
    end, 26)
    allRows[#allRows + 1] = row
  end
  -- 数值行：左侧名称+说明，右侧「－ 数值 ＋」，和自定义界面缩放同一套几何。
  -- 值直接写 gfx[row.key]（走 setvApply），点中间数字恢复 row.def。
  local function setvStepRow(parent, row, y, bh, noteY, noteSize)
    setvText(parent, row.label, -730, y + 4, 300, 36, 22, C_DIM, LUI.Alignment.Left)
    if row.note then setvText(parent, row.note, -730, y + (noteY or 42), 320, 26, noteSize or 15, C_HINT, LUI.Alignment.Left) end
    local h = bh or 76
    local bw, vw, gap = 160, 280, 10
    local x0 = 1030 - (bw * 2 + vw + gap * 2)
    local id = 'setv_' .. row.key
    setvBtn(parent, id .. '_dec', '－', x0, y, bw, h, function()
      setvApply(row, setvStepVal(row, gfx[row.key]) - row.num.step)
    end, 26)
    setvBtn(parent, id .. '_val', setvStepText(row, gfx[row.key]), x0 + bw + gap, y, vw, h, function()
      setvApply(row, row.def)
    end, 24)
    setvStepTexts[row] = setvPaint[id .. '_val'].txt
    setvBtn(parent, id .. '_inc', '＋', x0 + bw + vw + gap * 2, y, bw, h, function()
      setvApply(row, setvStepVal(row, gfx[row.key]) + row.num.step)
    end, 26)
    allRows[#allRows + 1] = row
  end
  local setvShow   -- 行建好之后才有值；页签回调只在点击时用它
  for i = 1, #STG_TABS do
    local t = STG_TABS[i]
    setvBtn(ov, 'setv_tab_' .. t[1], t[2], -1040, -460 + (i - 1) * 100, 250, 86,
      function() setvShow(t[1]) end, 26)
  end
  for _, tab in ipairs({ 'display', 'image', 'detail', 'adv', 'kbm' }) do
    local rows = STG_ROWS[tab]
    local step, bh, noteY, noteSize = setvMetrics(#rows)
    for i = 1, #rows do
      local row = rows[i]
      local y = -392 + (i - 1) * step
      if row.scale then
        setvScaleRow(containers[tab], row, y, bh, noteY, noteSize)
      elseif row.num then
        setvStepRow(containers[tab], row, y, bh, noteY, noteSize)
      else
        setvRow(containers[tab], row, y, bh, noteY, noteSize)
      end
    end
  end

  -- 键鼠页脚注：两句必须在页面上说清（改完回大厅再进对局；默认关是为了稳定性）。
  do
    local box = containers.kbm
    setvText(box, '改完回大厅再进对局：设置提交后才会把键位/灵敏度交给键鼠模块。', -730, -30, 1700, 30, 19, C_HINT, LUI.Alignment.Left)
    setvText(box, '键鼠默认关闭，避免影响稳定性；异常时把「启用键鼠」关掉、重进大厅即可。', -730, 12, 1700, 30, 19, C_HINT, LUI.Alignment.Left)
    setvText(box, '本页只写设置文件里的 gfx 数值，不在设置页里注入任何原生 hook。', -730, 54, 1700, 30, 19, C_HINT, LUI.Alignment.Left)
  end

  -- 键位页：21 个动作；两列 × 每列 11 行，行高 56px（>=44px 稳定可点）、行距 68。
  -- 点一行在候选键之间循环（Mouse1/Mouse2/W/A/S/D/Space/Ctrl/Shift/F/G/V/Tab/None），
  -- 只改当前动作：gfx['kbm_'..action] = 数值键码（None = -1），立即刷新本行文字。
  do
    local box = containers.keys
    local PER, colw, gapx, y0, step, bh = 11, 850, 20, -392, 68, 56
    local function kbmShow(act, def)
      local code = tonumber(gfx['kbm_' .. act])
      if code ~= nil then
        for i = 1, #STG_KBM_KEYS do
          if STG_KBM_KEYS[i][1] == code then return STG_KBM_KEYS[i][2] end
        end
        return 'None'
      end
      -- 没改过：显示 kbm.js 的多键默认文本（与 ACT 逐项一致，测试会对账）。
      return def .. '（默认）'
    end
    local function kbmNext(act, def)
      local code = tonumber(gfx['kbm_' .. act])
      local idx
      if code ~= nil then
        for i = 1, #STG_KBM_KEYS do if STG_KBM_KEYS[i][1] == code then idx = i break end end
      else
        -- 没改过：从默认绑定的第一个键开始；它的键名不在候选里就从第一个候选开始。
        local first = tostring(def):match('^[^,]+') or ''
        for i = 1, #STG_KBM_KEYS do if STG_KBM_KEYS[i][2] == first then idx = i break end end
      end
      local n = #STG_KBM_KEYS
      local pick = idx and (idx % n) + 1 or 1
      -- 沿用 setvApply：只写 gfx 数值 + pendingSettings（不碰任何原生接口）。
      setvApply({ key = 'kbm_' .. act }, STG_KBM_KEYS[pick][1])   -- None = -1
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
        if p then pcall(function() p.txt:setText(a[2] .. '  ' .. kbmShow(a[1], a[3])) end) end
      end, 20, nil, 4)
    end
    setvText(box, '点按一行循环候选键：Mouse1 → Mouse2 → W → A → S → D → Space → Ctrl → Shift → F → G → V → Tab → None（不绑定）',
      -730, y0 + PER * step, 1760, 28, 18, C_HINT, LUI.Alignment.Left)
  end

  -- 高级页最后一行是动作（不是取值）：导出日志。和 beta8 一样只置一个标记，
  -- 泵把它发成 'export-logs:'，harness 的 labExportLogs() 负责落盘。
  do
    local box = containers.adv
    local y = -392 + #STG_ROWS.adv * 84
    setvText(box, '导出日志', -730, y + 4, 300, 36, 22, C_DIM, LUI.Alignment.Left)
    -- 文件位置写死在界面上：崩溃的是别人时，唯一要跟他要的就是这个文件。
    setvText(box, '写 Download/WZM-logs.txt（没权限就落到媒体目录）', -730, y + 42, 330, 26, 15, C_HINT, LUI.Alignment.Left)
    local expTip = setvText(box, '', 140, y + 24, 700, 34, 18, C_HINT, LUI.Alignment.Left)
    setvBtn(box, 'setv_export_logs', '导出日志', -400, y, 500, 76, function()
      local lb = rawget(_G, 'ProjectWZMLocalCustomization')
      if type(lb) ~= 'table' then return end
      lb.exportLogs = true
      pcall(function() expTip:setText('已排队：1 秒后写到 Download/WZM-logs.txt') end)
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
  setvShow = function(name)
    for k, c in pairs(containers) do setVisible(c, k == name) end
    for i = 1, #STG_TABS do setvPaintBtn('setv_tab_' .. STG_TABS[i][1], STG_TABS[i][1] == name) end
    for i = 1, #allRows do setvPaintRow(allRows[i]) end
  end
  setvShow('display')

  -- 返回键：引擎把 B/back 发给最上层可聚焦元素的链，点过我们的按钮后就会冒到 overlay。
  ov:registerEventHandler('button_secondary', function() setvClose() return true end)
  for _, ev in ipairs({ 'back', 'menu_back', 'ui_back', 'menu_backbutton', 'on_back' }) do
    pcall(function() ov:registerEventHandler(ev, function() setvClose() return true end) end)
  end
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
    local ok, m = pcall(M.nativeBase, controller, '设置')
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
