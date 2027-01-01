# -*- coding: utf-8 -*-
"""设置页「键鼠 / 键位」子页的离线测试（不需要设备）。

    python tests/python/test_settings_kbm.py
    python -m unittest discover -s tests/python -p 'test_*.py'

三层：
  1) 源码契约：8 个页签的顺序、22 个动作 / 38 个候选键与 src/js/kbm.js 的 ACT / KEY 逐项一致、
     22 个 kbm_<action> 数值键被 clean_base.gfx_extra() 补进桥的 GFX 白名单（否则重启丢）；
  2) 行为：在最小 LUI 桩里真跑 M.buildSettingsInto(ov)，按页签 / 按行，断言 gfx 数值写入、
     点按循环 38 个候选键、键位页 22 行两列布局（行高 >= 44px、不与「完成」重叠）；
  3) 接线：src/js/settings_runtime.js 的 kbmSync 把 settings-save 的 gfx 交给 labKbm（node 行为
     测试在 tests/js/settings_runtime_test.js）。
"""
import os
import re
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

SETTINGS = os.path.join(ROOT, 'src', 'lua', 'part_settings.lua')
KBM = os.path.join(ROOT, 'src', 'js', 'kbm.js')
GFX = os.path.join(ROOT, 'src', 'js', 'settings_runtime.js')

TABS = ['display', 'image', 'detail', 'adv', 'kbm', 'keys', 'name', 'about']
PAGE = os.path.join(ROOT, 'src', 'lua', 'lab_page.lua')


class LocalSidebarContractTest(unittest.TestCase):
    def test_regular_spacing_and_bottom_done(self):
        p = read(PAGE)
        self.assertIn('local TAB_H, SIDE_TOP, TAB_STEP = 88, -431, 95', p)
        self.assertIn('mkTile(menu, -1080, -445, 252, 875, C_PANEL, 0.9)', p)
        self.assertIn("button(menu, 'done', '完成', -1068, 332, 228, 88, function()", p)


def read(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


def section(src, start, end):
    i = src.index(start)
    j = src.index(end, i)
    return src[i:j]


def lua_tabs(src):
    part = section(src, 'local STG_TABS', 'local STG_SCALE_MIN')
    return [(m.group(1), m.group(2)) for m in
            re.finditer(r"\{ '([a-z_]+)', '([^']+)' \}", part)]


def lua_keys(src):
    part = section(src, 'local STG_KBM_KEYS', '-- 动作顺序')
    return [(int(a), b) for a, b in
            re.findall(r"\{ (-?\d+), '([A-Za-z0-9]+)' \}", part)]


def lua_actions(src):
    part = section(src, 'local STG_KBM_ACTIONS', '-- 键位页 22')
    return [(a, b, c) for a, b, c in
            re.findall(r"\{ '([a-z_]+)', '([^']+)', '([^']*)' \}", part)]


def js_act(src):
    part = src[src.index('var ACT=['):src.index('];', src.index('var ACT=['))]
    return [(a, b) for a, b in
            re.findall(r"\['([a-z_]+)','([^']*)','[a-z]+',(?:0x[0-9a-f]+|0)\]", part)]


def js_key(src):
    part = section(src, 'var KEY=[', '];\n')
    return [(int(a), b) for a, b in re.findall(r"\[(-?\d+),'([A-Za-z0-9]+)'\]", part)]


class SourceTest(unittest.TestCase):
    def test_eight_tabs_in_order(self):
        tabs = lua_tabs(read(SETTINGS))
        self.assertEqual([t[0] for t in tabs], TABS)
        self.assertEqual([t[1] for t in tabs], ['显示', '图像', '细节', '高级',
                                                  '键鼠', '键位', '改名', '关于'])

    def test_candidate_keys_match_kbm(self):
        """页面写的数值键码必须和 kbm.js 的 KEY 表逐项一致（写错 = 静默绑错键）。"""
        self.assertEqual(lua_keys(read(SETTINGS)), js_key(read(KBM)))
        keys = lua_keys(read(SETTINGS))
        self.assertEqual(len(keys), 38)
        self.assertEqual(keys[-2], (-1, 'None'))
        self.assertEqual(keys[-1], (1000, 'Default'))
        for code, _ in keys:
            self.assertTrue(-1 <= code <= 1000, code)   # 桥的 GFX 白名单是 [-1,1000]
        # Every key named by any built-in default must be selectable again, including mouse 3/4/5 and wheels.
        default_tokens = set()
        for _, _, c in lua_actions(read(SETTINGS)):
            default_tokens.update(w.lower() for w in c.split(','))
        candidates = {name.lower() for _, name in keys}
        self.assertTrue(default_tokens <= candidates, sorted(default_tokens - candidates))

    def test_twenty_two_actions_match_kbm(self):
        acts = lua_actions(read(SETTINGS))
        self.assertEqual([(a, c) for a, _, c in acts], js_act(read(KBM)))
        self.assertEqual(len(acts), 22)
        names = [b for _, b, _ in acts]
        self.assertEqual(len(set(names)), 22)
        for _, zh, _ in acts:
            self.assertRegex(zh, r'[\u4e00-\u9fff]')

    def test_gfx_whitelist_covers_kbm_keys(self):
        """gfx_extra() 从 key = '...' 自动补白名单；22 个 kbm_ 键漏一个，重启就丢。"""
        import clean_base as C
        extra = C.gfx_extra()
        for key in ('keyboard_mouse', 'mouse_sensitivity', 'mouse_ads_scale', 'invert_y'):
            self.assertIn('%s:[-1,1000]' % key, extra, key)
        for action, _, _ in lua_actions(read(SETTINGS)):
            self.assertIn('kbm_%s:[-1,1000]' % action, extra, action)

    def test_page_only_writes_gfx_numbers(self):
        src = read(SETTINGS)
        self.assertIn('setvApply(r, chosen)', src)
        self.assertIn("other ~= act and kbmBoundTo(other, token)", src)
        self.assertNotIn('labKbm', src)   # 页面不直接碰 JS 模块，只写 gfx + pendingSettings

    def test_hit_sound_toggle_is_persisted_and_on_by_default(self):
        """COD20 命中音效开关默认开；key 必须进入 clean_base.gfx_extra() 白名单。"""
        src = read(SETTINGS)
        self.assertIn("key = 'hit_sound', label = 'COD20 命中音效', def = 1", src)
        import clean_base as C
        self.assertIn('hit_sound:[-1,1000]', C.gfx_extra())

    def test_labgfx_forwards_to_labkbm(self):
        src = read(GFX)
        self.assertIn('kbmSync(gfx)', src)
        self.assertIn('K.applySettings(gfx)', src)
        self.assertIn('K.boot({settings:kbmGfx,enable:true})', src)
        self.assertIn('Number(st.cfg.keyboard_mouse)===1', src)
        self.assertIn('function kbmApply()', src)
        self.assertIn('K.stop()', src)


STUB = r"""
_1080p = 1
FONTS = { PrimaryBold = { File = 'bold' }, GetFont = function(f) return f end }
LUI = { Alignment = { Left = 1, Center = 2, Right = 3 } }

function __mkEl(kind)
  local e = { kind = kind, children = {}, events = {}, alpha = 1, text = '', rgb = 0 }
  local function add(k, f) e[k] = f end
  add('SetAnchorsAndPosition', function(self, a, b, c, d, l, t, r, bo) self.rect = { l, t, r, bo } end)
  add('addElement', function(self, c) self.children[#self.children + 1] = c end)
  add('getFirstChild', function(self) return self.children[1] end)
  add('getNextSibling', function(self) return nil end)
  add('RemoveFromParent', function(self) self.removed = true end)
  add('SetAlpha', function(self, a) self.alpha = a end)
  add('GetAlpha', function(self) return self.alpha end)
  add('SetRGBFromInt', function(self, c) self.rgb = c end)
  add('SetFont', function(self) end)
  add('SetFontSize', function(self, s) self.size = s end)
  add('SetAlignment', function(self, a) self.align = a end)
  add('setText', function(self, t) self.text = t end)
  add('getText', function(self) return self.text end)
  add('SetVisible', function(self, v) self.visible = v end)
  add('setImage', function(self, m) self.image = m end)
  add('registerEventHandler', function(self, n, f) self.events[n] = f end)
  add('processEvent', function(self, ev)
    local f = self.events[(ev or {}).name]
    if f then return f(ev) end
  end)
  add('SetHandleMouseTree', function(self, on) self.mouse = on end)
  add('SetHandleTouchTree', function(self, on) self.touch = on end)
  add('SetHandleMouse', function(self, on) self.mouse = on end)
  add('SetFocusable', function(self, on) self.focus = on end)
  return e
end

LUI.UIElement = { new = function() return __mkEl('el') end }
LUI.UIText    = { new = function() return __mkEl('text') end }
LUI.UIImage   = { new = function() return __mkEl('img') end }
LUI.UIButton  = { new = function() return __mkEl('btn') end }

RegisterMaterial = function(m) return m end
MP = { GetLobbyMapImage = function(ref) return 'lobbymap_' .. tostring(ref) end }
Lobby = { GetLobbyHostGamertag = function() return 'StackTester#123' end }
"""

HARNESS = r"""
local M = M
local RES = {}
local function ck(name, cond, detail)
  RES[#RES + 1] = { name = name, ok = (cond and true or false), detail = tostring(detail or '') }
end

local function findEl(root, id)
  if not root then return nil end
  if root.id == id then return root end
  for _, c in ipairs(root.children or {}) do
    local r = findEl(c, id)
    if r then return r end
  end
end

local function findText(root, sub)
  if not root then return nil end
  if root.kind == 'text' and type(root.text) == 'string' and root.text:find(sub, 1, true) then
    return root
  end
  for _, c in ipairs(root.children or {}) do
    local r = findText(c, sub)
    if r then return r end
  end
end

local function pressEl(root, id)
  local e = findEl(root, id)
  if not e then return false end
  e:processEvent({ name = 'button_action' })
  return true
end

local lab = { rendererOptions = {} }
rawset(_G, 'ProjectWZMLocalCustomization', lab)
local gfx = lab.rendererOptions
local ov = LUI.UIElement.new()
ov.id = 'ov'
M.buildSettingsInto(ov)

-- 页签：数量 / 顺序 / 几何
local tabs = {}
for _, c in ipairs(ov.children) do
  if type(c.id) == 'string' and c.id:sub(1, 9) == 'setv_tab_' then tabs[#tabs + 1] = c end
end
ck('页签 8 个', #tabs == 8, #tabs)
local want = { 'display', 'image', 'detail', 'adv', 'kbm', 'keys', 'name', 'about' }
for i = 1, #want do
  ck('页签顺序 ' .. i, tabs[i] and tabs[i].id == 'setv_tab_' .. want[i], tabs[i] and tabs[i].id)
end
local done = findEl(ov, 'setv_done')
-- 桩里的 rect = { left, top, right, bottom }（引擎 SetAnchorsAndPosition 的后四个参数）
local last = tabs[#tabs].rect
ck('第 8 个页签 y=306..394（含 YOFF=72）', last[3] == 306 and last[4] == 394, last[3] .. '..' .. last[4])
ck('最后一个页签避开「完成」', last[4] < done.rect[3], last[4] .. '<' .. done.rect[3])
ck('页签高 88（与本地页一致）', last[4] - last[3] == 88, last[4] - last[3])
ck('完成高 88 且贴底', done.rect[4] - done.rect[3] == 88 and done.rect[4] == 492, done.rect[3] .. '..' .. done.rect[4])
for i = 2, #tabs do
  local gap = tabs[i].rect[3] - tabs[i - 1].rect[4]
  ck('页签之间有空隙 ' .. i, gap >= 5, gap)
end

-- 键鼠页：4 项
ck('切到键鼠页', pressEl(ov, 'setv_tab_kbm'))
local kb = findEl(ov, 'setv_page_kbm')
ck('键鼠页容器可见', kb and kb.visible == true)
ck('显示页已隐藏', findEl(ov, 'setv_page_display').visible == false)
for _, t in ipairs({ '启用键鼠', '鼠标灵敏度', '瞄准倍率', '反转 Y 轴' }) do
  ck('键鼠页有「' .. t .. '」', findText(kb, t) ~= nil)
end
for _, id in ipairs({ 'setv_keyboard_mouse_1', 'setv_keyboard_mouse_2',
                      'setv_mouse_sensitivity_dec', 'setv_mouse_sensitivity_val', 'setv_mouse_sensitivity_inc',
                      'setv_mouse_ads_scale_dec', 'setv_mouse_ads_scale_val', 'setv_mouse_ads_scale_inc',
                      'setv_invert_y_1', 'setv_invert_y_2' }) do
  ck('键鼠页控件 ' .. id, findEl(kb, id) ~= nil)
end
ck('说明：改完回大厅再进对局', findText(kb, '改完回大厅再进对局') ~= nil)
ck('说明：默认关闭', findText(kb, '键鼠默认关闭') ~= nil)

-- 4 项都只写 gfx 数值 + pendingSettings
pressEl(ov, 'setv_keyboard_mouse_2')
ck('启用键鼠 -> gfx.keyboard_mouse=1', gfx.keyboard_mouse == 1 and type(gfx.keyboard_mouse) == 'number', gfx.keyboard_mouse)
ck('改动置 pendingSettings', lab.pendingSettings == true)
pressEl(ov, 'setv_invert_y_2')
ck('反转 Y 轴 -> gfx.invert_y=1', gfx.invert_y == 1, gfx.invert_y)
pressEl(ov, 'setv_mouse_sensitivity_dec')
ck('灵敏度默认 1.0，－ -> 0.9', gfx.mouse_sensitivity == 0.9 and type(gfx.mouse_sensitivity) == 'number', gfx.mouse_sensitivity)
pressEl(ov, 'setv_mouse_sensitivity_inc')
ck('＋ -> 1.0', gfx.mouse_sensitivity == 1, gfx.mouse_sensitivity)
gfx.mouse_sensitivity = 2.4
pressEl(ov, 'setv_mouse_sensitivity_dec')
ck('灵敏度夹到 0.2~3.0', gfx.mouse_sensitivity == 2.3, gfx.mouse_sensitivity)
pressEl(ov, 'setv_mouse_sensitivity_val')
ck('点中间数字恢复默认 1.0', gfx.mouse_sensitivity == 1, gfx.mouse_sensitivity)
pressEl(ov, 'setv_mouse_ads_scale_dec')
ck('瞄准倍率默认 0.6，－ -> 0.5', gfx.mouse_ads_scale == 0.5 and type(gfx.mouse_ads_scale) == 'number', gfx.mouse_ads_scale)

-- 细节页：着色器质量必须按 默认 / 低 / 中 / 原生 的顺序（2026-12-20 用户实测纠正）。
ck('切到细节页', pressEl(ov, 'setv_tab_detail'))
local detailPage = findEl(ov, 'setv_page_detail')
ck('细节页可见', detailPage and detailPage.visible == true)
local shaderLabels = {}
for i = 1, 4 do
  local b = findEl(detailPage, 'setv_shader_quality_' .. i)
  local ft = b and findText(b, '')
  shaderLabels[i] = ft and ft.text or ''
end
ck('着色器顺序 = 默认/低/中/原生', shaderLabels[1] == '默认' and shaderLabels[2] == '低' and shaderLabels[3] == '中' and shaderLabels[4] == '原生', table.concat(shaderLabels, '/'))
pressEl(ov, 'setv_shader_quality_4')
ck('着色器原生写入值 0（默认 -1 仍可选）', gfx.shader_quality == 0, gfx.shader_quality)
pressEl(ov, 'setv_shader_quality_1')
ck('着色器回默认写 -1', gfx.shader_quality == -1, gfx.shader_quality)

-- 键位页：22 行 / 两列 / 行高
ck('切到键位页', pressEl(ov, 'setv_tab_keys'))
local keysPage = findEl(ov, 'setv_page_keys')
ck('键位页容器可见', keysPage and keysPage.visible == true)
local rows = {}
for _, c in ipairs(keysPage.children) do
  if type(c.id) == 'string' and c.id:sub(1, 9) == 'setv_key_' then rows[#rows + 1] = c end
end
ck('键位页 22 行', #rows == 22, #rows)
local firstIds = { 'move_forward', 'move_back', 'move_left', 'move_right', 'fire', 'aim', 'jump',
                    'crouch', 'sprint', 'reload', 'switch_weapon', 'tactical', 'lethal', 'melee',
                    'menu', 'map', 'dpad_up', 'dpad_down', 'dpad_left', 'dpad_right', 'free_mouse', 'inspect' }
for i = 1, #firstIds do
  ck('键位行动作 ' .. i .. ' ' .. firstIds[i], rows[i] and rows[i].id == 'setv_key_' .. firstIds[i],
     rows[i] and rows[i].id)
end
local hmin = 1000
for i = 1, #rows do
  local h = rows[i].rect[4] - rows[i].rect[3]
  if h < hmin then hmin = h end
end
ck('每行高度 >= 44px', hmin >= 44, hmin)
ck('第 1 行在左列 y=-320（含 YOFF=72）', rows[1].rect[3] == -320 and rows[1].rect[1] == -730, rows[1].rect[1] .. ',' .. rows[1].rect[3])
ck('第 12 行换到右列', rows[12].rect[1] == 140 and rows[12].rect[3] == -320, rows[12].rect[1] .. ',' .. rows[12].rect[3])
ck('第 11 行是左列最后一行', rows[11].rect[3] == -320 + 10 * 68, rows[11].rect[3])
local overlap = false
for i = 1, #rows do
  local a, b = rows[i].rect, done.rect
  if a[3] < b[4] and b[3] < a[4] and a[1] < b[2] and b[1] < a[2] then overlap = true end
end
ck('键位行与「完成」不占用同一块', not overlap, 'x/y rect intersection')
ck('行内显示中文名', findText(rows[1], '前进') ~= nil)
ck('未改过的动作显示默认绑定', findText(rows[1], 'W,Up（默认）') ~= nil, findText(rows[1], '前进') and findText(rows[1], '前进').text)
ck('默认多键完整显示', findText(rows[11], 'E,1,2,WheelUp,WheelDown（默认）') ~= nil)
ck('页面说明新的冲突/恢复规则', findText(keysPage, '占用其他动作的键时自动解除对方') ~= nil)

-- 首击不再跳到下一个候选撞键：前进默认 W,Up -> 下一个 A；左移默认占用 A，被明确解除而非同时触发两个动作。
pressEl(ov, 'setv_key_move_forward')
ck('前进改绑 A', gfx.kbm_move_forward == 29, gfx.kbm_move_forward)
ck('冲突的左移被明确解除为 None', gfx.kbm_move_left == -1, gfx.kbm_move_left)
ck('冲突行文字立即变为 None', findText(rows[3], 'None') ~= nil, findText(rows[3], '左移') and findText(rows[3], '左移').text)
ck('当前行显示新键 A', findText(rows[1], 'A') ~= nil and findText(rows[1], '（默认）') == nil)
-- 菜单默认 Escape 现已是候选：下一项 M 会解除地图默认（Tab,M）的占用。
pressEl(ov, 'setv_key_menu')
ck('菜单从 Escape -> M', gfx.kbm_menu == 41, gfx.kbm_menu)
ck('地图的 M 默认占用被解除', gfx.kbm_map == -1, gfx.kbm_map)
ck('地图行显示 None', findText(rows[16], 'None') ~= nil, findText(rows[16], '地图') and findText(rows[16], '地图').text)

-- 开火从默认 Mouse1 -> Mouse2 ... 完整 38 项含私有鼠标键/滚轮、None、Default。
local CAND = { 900, 901, 51, 29, 47, 32, 62, 113, 59, 34, 35, 37, 50, 61, 19, 20, 21, 22, 31, 46,
               33, 8, 9, 45, 111, 41, 48, 30, 54, 52, 57, 902, 903, 904, 905, 906, -1, 1000 }
local seen = {}
for i = 1, 37 do
  pressEl(ov, 'setv_key_fire')
  local v = gfx.kbm_fire
  if type(v) == 'number' then seen[v] = true end
end
ck('第 37 次循环到 Default=1000', gfx.kbm_fire == 1000, gfx.kbm_fire)
ck('Default 行显示恢复默认绑定', findText(rows[5], 'Mouse1（默认）') ~= nil, findText(rows[5], '开火') and findText(rows[5], '开火').text)
ck('循环覆盖除 Mouse1 外所有 37 个候选', (function()
  for _, c in ipairs(CAND) do if c ~= 900 and not seen[c] then return false, c end end
  return true
end)())
gfx.kbm_aim = 1000   -- 瞄准显示/运行都回到默认 Mouse2；也必须被识别为占用
pressEl(ov, 'setv_key_fire')
ck('Default 之后回到 Mouse2', gfx.kbm_fire == 901, gfx.kbm_fire)
ck('行文字立即更新为 Mouse2', findText(rows[5], 'Mouse2') ~= nil and findText(rows[5], '（默认）') == nil,
   findText(rows[5], '开火') and findText(rows[5], '开火').text)
ck('开火改为 Mouse2 时瞄准（含 Default 恢复态）占用被解除', gfx.kbm_aim == -1, gfx.kbm_aim)
ck('gfx 键是数值不是字符串', type(gfx.kbm_fire) == 'number')
ck('键位改动置 pendingSettings', lab.pendingSettings == true)
ck('没有 ProjectWZMPageError', rawget(_G, 'ProjectWZMPageError') == nil, rawget(_G, 'ProjectWZMPageError'))

-- 高级页：COD20 命中音效在线程优化下方，默认开，写 gfx 数值 + pendingSettings
ck('切到高级页', pressEl(ov, 'setv_tab_adv'))
local adv = findEl(ov, 'setv_page_adv')
ck('高级页可见', adv and adv.visible == true)
ck('高级页有「COD20 命中音效」', findText(adv, 'COD20 命中音效') ~= nil)
local thBtn = findEl(adv, 'setv_thread_1')
local sndOn = findEl(adv, 'setv_hit_sound_2')
local sndOff = findEl(adv, 'setv_hit_sound_1')
ck('COD20 命中音效在线程优化下方', thBtn and sndOn and sndOn.rect[3] > thBtn.rect[3])
ck('默认开：开按钮与线程优化开状态同色', sndOn and thBtn and sndOn.children[1].rgb == thBtn.children[1].rgb)
ck('默认开：关按钮未选中', sndOff and thBtn and sndOff.children[1].rgb ~= sndOn.children[1].rgb)
ck('开关默认值来自 gfx/def', sndOn and type(sndOn.rect) == 'table')
pressEl(ov, 'setv_hit_sound_1')
ck('关闭 -> gfx.hit_sound=0', gfx.hit_sound == 0 and type(gfx.hit_sound) == 'number', gfx.hit_sound)
pressEl(ov, 'setv_hit_sound_2')
ck('打开 -> gfx.hit_sound=1', gfx.hit_sound == 1, gfx.hit_sound)
return RES
"""


class SettingsSourceContractTest(unittest.TestCase):
    def test_native_back_button_and_yoff(self):
        src = open(os.path.join(os.path.dirname(__file__), '..', '..', 'src', 'lua', 'part_settings.lua'), encoding='utf-8').read()
        self.assertIn("findById(ov, 'MobileBackButton')", src)
        self.assertIn("nb:registerEventHandler('button_action', function() setvClose() return true end)", src)
        self.assertIn('px(y + YOFF), px(y + h + YOFF)', src)


class BehaviourTest(unittest.TestCase):
    def test_settings_pages(self):
        try:
            import lupa
        except ImportError:
            self.skipTest('needs lupa')
        import clean_base
        page = clean_base.page_source()
        lua = lupa.LuaRuntime()
        lua.compile(page)
        lua.execute(STUB)
        module = lua.execute(page)
        self.assertIsNotNone(module)
        lua.globals().M = module
        result = lua.execute(HARNESS)
        checks = []
        for row in result.values():
            checks.append((row['name'], bool(row['ok']), row['detail']))
        self.assertTrue(checks)
        bad = [c for c in checks if not c[1]]
        self.assertEqual(bad, [], '\n'.join('%s (%s)' % (n, d) for n, _, d in bad))


if __name__ == '__main__':
    unittest.main(verbosity=2)
