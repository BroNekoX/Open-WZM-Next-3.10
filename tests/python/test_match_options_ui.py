# -*- coding: utf-8 -*-
"""本地对局「对局」子页：8 张同布局卡、无小字、视角从高级迁入。"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding='utf-8') as f:
        return f.read()


STUB = r"""
_1080p = 1
FONTS = { PrimaryBold = { File = 'bold' }, GetFont = function(f) return f end }
LUI = { Alignment = { Left = 1, Center = 2, Right = 3 } }
LUI.FlowManager = { RequestAddMenu = function() end, RequestLeaveMenuByName = function() end }

function __mkEl(kind)
  local e = { kind = kind, children = {}, events = {}, alpha = 1, text = '', rgb = 0 }
  local function add(k, f) e[k] = f end
  add('SetAnchorsAndPosition', function(self, a, b, c, d, l, t, r, bo) self.rect = { l, t, r, bo } end)
  add('addElement', function(self, c) self.children[#self.children + 1] = c; c.parent = self end)
  add('getFirstChild', function(self) return self.children[1] end)
  add('getNextSibling', function(self)
    if not self.parent then return nil end
    for i, child in ipairs(self.parent.children) do
      if child == self then return self.parent.children[i + 1] end
    end
  end)
  add('RemoveFromParent', function(self)
    if self.parent then
      for i, child in ipairs(self.parent.children) do
        if child == self then table.remove(self.parent.children, i); break end
      end
      self.parent = nil
    end
    self.removed = true
  end)
  add('closeTree', function(self)
    while self.children[1] do self.children[1]:closeTree() end
    self:RemoveFromParent()
    self.closed = true
  end)
  add('IsVisible', function(self) return self.visible ~= false end)
  add('setPriority', function() end)
  add('Wait', function(self) self.wait = {}; return self.wait end)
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
  add('addEventHandler', function(self, n, f)
    local old = self.events[n]
    self.events[n] = function(ev)
      if old then old(ev) end
      return f(self, ev)
    end
  end)
  add('processEvent', function(self, ev)
    local f = self.events[(ev or {}).name]
    if f then return f(ev) end
  end)
  return e
end

LUI.UIElement = { new = function() return __mkEl('el') end }
LUI.UIText    = { new = function() return __mkEl('text') end }
LUI.UIImage   = { new = function() return __mkEl('img') end }
LUI.UIButton  = { new = function() return __mkEl('btn') end }

MenuBuilder = { BuildRegisteredType = function(kind) return __mkEl('menu') end,
                LoadFile = function() end }
FenceGroups = {}
RegisterMaterial = function(m) return m end
MP = { GetLobbyMapImage = function(ref) return 'lobbymap_' .. tostring(ref) end }
ProjectWZMMPMaps = { { ref = 'mp_mgl_rust', name = 'Rust' } }
ProjectWZMMPModes = { { ref = 'war', name = 'War' } }
"""

HARNESS = r"""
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

local lab = {
  rendererOptions = {}, matchRules = {}, combat = {}, mapPacks = {},
  selectedMap = 'mp_mgl_escape4', gameMode = 'br', pageTab = 'match',
  squadSize = 2, botDifficulty = 0, thirdPerson = false, side = 2, threadOpt = 0,
  friendlyBots = 5, enemyBots = 6, brCounts = {},
  selectedBRCount = function() return 48 end,
}
rawset(_G, 'ProjectWZMLocalCustomization', lab)
-- 其余页面只在各自的入口调用；这里只测「对局」子页，不需要它们的环境。
M.buildBrInto = nil
M.buildRoom = nil
M.buildDownloadInto = nil

local menu = M.build(0)
ck('build 返回菜单', menu ~= nil)

local view1, view2 = findEl(menu, 'view_1'), findEl(menu, 'view_2')
ck('对局子页有视角「第一人称」', view1 ~= nil and findText(view1, '第一人称') ~= nil)
ck('对局子页有视角「第三人称」', view2 ~= nil and findText(view2, '第三人称') ~= nil)
ck('高级旧视角按钮已删除', findEl(menu, 'av_1') == nil and findEl(menu, 'av_2') == nil)

local box = view1 and view1.parent
ck('视角按钮挂在 match 容器', box ~= nil and box.visible == true)
local tiles = {}
for _, c in ipairs(box and box.children or {}) do
  if c.kind == 'img' then tiles[#tiles + 1] = c end
end
ck('对局子页 8 张卡（2 列 × 4 行）', #tiles == 8, #tiles)
local wantTitles = { '无 限 血 量', '伤 害 倍 率', '射 速', '移 动 速 度', '无 限 弹 药', '无 后 座', '固 定 人 机', '视 角' }
for i = 1, #wantTitles do
  ck('第 ' .. i .. ' 项有标题 ' .. wantTitles[i], findText(box, wantTitles[i]) ~= nil)
end
local wantTop = { -338, -338, -128, -128, 82, 82, 292, 292 }
local maxBottom = 0
for i = 1, #tiles do
  local r = tiles[i].rect
  -- 桩按 SetAnchorsAndPosition 的传参顺序记 rect={left,right,top,bottom}。
  ck('第 ' .. i .. ' 项同宽 880', r[2] - r[1] == 880, r[2] - r[1])
  ck('第 ' .. i .. ' 项同高 196', r[4] - r[3] == 196, r[4] - r[3])
  ck('第 ' .. i .. ' 项在 2×4 网格上', r[3] == wantTop[i] and r[1] == ((i % 2 == 1) and -780 or 140), r[1] .. ',' .. r[3])
  if r[4] > maxBottom then maxBottom = r[4] end
end
ck('8 项都在主卡片内', maxBottom <= 502, maxBottom)
ck('最后两项不是旧矮条', #tiles >= 8 and tiles[7].rect[4] - tiles[7].rect[3] == 196 and tiles[8].rect[4] - tiles[8].rect[3] == 196)

local txt = {}
local function walk(n) if n.kind == 'text' then txt[n.text] = true end for _, c in ipairs(n.children or {}) do walk(c) end end
walk(menu)
ck('小字「对敌伤害倍率」已删除', not txt['对敌伤害倍率'] and not txt['免疫敌方伤害'])
ck('固定人机旧说明小字已删除', not txt['多人模式：所有人机原地不动'])

ck('固定人机仍有关/开', findEl(box, 'fixed_0') ~= nil and findEl(box, 'fixed_1') ~= nil)
ck('视角第一人称可点', pressEl(menu, 'view_1') and lab.thirdPerson == false, lab.thirdPerson)
ck('视角第三人称可点，立即写 lab', pressEl(menu, 'view_2') and lab.thirdPerson == true, lab.thirdPerson)
ck('视角切回第一人称', pressEl(menu, 'view_1') and lab.thirdPerson == false, lab.thirdPerson)
ck('固定人机开写 combat', pressEl(menu, 'fixed_1') and lab.combat.freezeBots == 1, lab.combat.freezeBots)
ck('固定人机关写 combat', pressEl(menu, 'fixed_0') and lab.combat.freezeBots == 0, lab.combat.freezeBots)
return RES
"""


class MatchOptionsUiTest(unittest.TestCase):
    def test_source_contract(self):
        page = read('src', 'lua', 'lab_page.lua')
        self.assertIn("title = '固 定 人 机'", page)
        self.assertIn("title = '视 角'", page)
        self.assertIn('for i, row in ipairs(MATCH_ROWS) do', page)
        for old in ('对敌伤害倍率', '免疫敌方伤害', '开火间隔倍率', '角色移动速度倍率',
                    '备弹 / 弹匣补充', '移除开火后坐力', '多人模式：所有人机原地不动'):
            self.assertNotIn(old, page)

    def test_viewport_fit_keeps_wide_phones_and_fits_tablets(self):
        try:
            import lupa
        except ImportError:
            self.skipTest('needs lupa')
        import clean_base
        lua = lupa.LuaRuntime()
        lua.execute(STUB)
        lua.globals().M = lua.execute(clean_base.page_source())
        # >=16:9 phones are left exactly as before (including 16:9's historical slight bleed).
        for w, h in ((2400, 1080), (1920, 1080)):
            lua.execute("_1080p=%s; LUI.primaryRoot={getRect=function() return 0,0,%s,%s end}" % (h / 1080, w, h))
            self.assertAlmostEqual(float(lua.eval('M.viewportFit()')), 1.0, places=6)
        # 4:3 tablet: 1600x1200, _1080p=1200/1080 -> design width 2160 needs 2/3.
        lua.execute("_1080p=1200/1080; LUI.primaryRoot={getRect=function() return 0,0,1600,1200 end}")
        self.assertAlmostEqual(float(lua.eval('M.viewportFit()')), 2/3, places=6)
        # 16:10 tablet: 2560x1600 -> 0.8 (same content width, real pixel width).
        lua.execute("_1080p=1600/1080; LUI.primaryRoot={getRect=function() return 0,0,2560,1600 end}")
        self.assertAlmostEqual(float(lua.eval('M.viewportFit()')), 0.8, places=6)

    def test_behavior_eight_cards(self):
        try:
            import lupa
        except ImportError:
            self.skipTest('needs lupa')
        import clean_base
        src = clean_base.page_source()
        lua = lupa.LuaRuntime()
        lua.compile(src)
        lua.execute(STUB)
        module = lua.execute(src)
        self.assertIsNotNone(module)
        lua.globals().M = module
        result = lua.execute(HARNESS)
        checks = [(row['name'], bool(row['ok']), row['detail']) for row in result.values()]
        self.assertTrue(checks)
        bad = [c for c in checks if not c[1]]
        self.assertEqual(bad, [], '\n'.join('%s (%s)' % (n, d) for n, _, d in bad))


if __name__ == '__main__':
    unittest.main(verbosity=2)
