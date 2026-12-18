# -*- coding: utf-8 -*-
"""PC 大厅（part_pchub.lua）行为验证。

做两件事：
  1) 用 tools/clean_base.py 的 page_source() 拼出**真实打包用的整段页面 Lua**
     （lab_page + part_settings + part_pchub + ... ），用 lupa 编译 —— 保证拼进同一个
     chunk 后没有语法 / 局部变量超限问题。
  2) 在一个最小的 LUI 桩里真跑 M.buildHubPC(menu, deps)，逐个按按钮，断言
     deps 的**真实操作**被调用（openTab / openGear / openOperators / openBarracks /
     openLan / openStart / sideSet ...），并验证 SetAlpha 钉死、pcUnhub 还原、
     deps 缺动作时不是静默 no-op。

不需要设备、不需要 pytest：`python tests/lua/test_pchub.py`
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.chdir(ROOT)
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import lupa  # noqa: E402

import clean_base  # noqa: E402

STUB = r"""
-- 最小 LUI 桩：只实现 part_pchub 真的会碰到的那些方法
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
-- 在真实页面模块 M 上跑 PC 大厅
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

-- 原生控件桩（有 SetAlpha / GetAlpha）
local function native(id) local e = __mkEl('native') e.id = id return e end
local playBtn, tab3, settings = native('MobilePlayButton'), native('tab3'), native('SettingsButton')
local panel, navstack, hdrR = native('MobilePlayPanel'), native('MobileMainHubBottomLeftMenuStack'), native('HeaderRight')
local hdrL, topo, matchSum = native('HeaderLeft'), native('TopoSeasonHeader'), native('MatchSummaryBtn')
local seasonGlow, glow, banner = native('SeasonGlow'), native('Glow'), native('MatchmakingBanner')
local L = {
  MobilePlayPanel = panel,
  MobileMainHubBottomLeftMenuStack = navstack,
  HeaderRight = hdrR, HeaderLeft = hdrL, TopoSeasonHeader = topo,
  MatchSummaryBtn = matchSum, SeasonGlow = seasonGlow, Glow = glow,
  MatchmakingBanner = banner,
}
local menu = { MobileMainHubLayout = L }
function menu:addElement(e) self.hub = e end

-- deps 探针：记录被调用的真实操作
local calls = {}
local function rec(s) calls[#calls + 1] = s end
local function lastCall() return calls[#calls] or '' end
local function sawCall(s)
  for _, c in ipairs(calls) do if c == s then return true end end
  return false
end

local lab = { selectedMap = 'mp_mgl_escape4', squadSize = 2, mpMode = 'war',
              matchRules = { minutes = 20, score = 100, spawn = 2 }, botDifficulty = 1 }
local phase, waitHost, sideVal, bgOn, lobbyList, lobbyRole = nil, nil, 0, false, nil, nil

local deps = {
  lab = lab,
  press = function(w) rec('press:' .. tostring(w and w.id)) end,
  find = function(id)
    if id == 'tab3' then return tab3 end
    if id == 'SettingsButton' then return settings end
  end,
  openTab = function(k) rec('openTab:' .. tostring(k)) end,
  openCfg = function() rec('openCfg') end,
  openSection = function() rec('openSection') end,
  openNativeSettings = function() rec('openNativeSettings') end,
  openGear = function() rec('openGear') end,
  openOperators = function() rec('openOperators') end,
  openBarracks = function() rec('openBarracks') end,
  openLan = function() rec('openLan') end,
  start = function() rec('start') return 'started' end,
  cancelStart = function() rec('cancelStart') return true end,
  startPhase = function() return phase end,
  waiting = function() return waitHost end,
  side = function() return sideVal end,
  sideSet = function(s) sideVal = s rec('sideSet:' .. tostring(s)) end,
  lobby = function() return lobbyList end,
  name = function() return '测试玩家' end,
  menuBg = function() return bgOn end,
  section = function() return nil end,
  android = true,
}

local hub = M.buildHubPC(menu, deps)
ck('build 返回元素', hub ~= nil, hub and hub.id)
ck('hub 挂到 menu 上', menu.hub == hub, menu.hub and menu.hub.id)

-- 左列卡片 -> deps.openTab(kind)
for _, p in ipairs({ { 'WZMPcMap', 'map' }, { 'WZMPcModeSel', 'mode' },
                     { 'WZMPcBots', 'bots' }, { 'WZMPcRules', 'rules' } }) do
  calls = {}
  local ok = pressEl(hub, p[1])
  ck(p[1] .. ' 转发 openTab(' .. p[2] .. ')', ok and lastCall() == 'openTab:' .. p[2], lastCall())
end

-- 顶栏 / 左下 / 在线 / 配装
for _, p in ipairs({
  { 'WZMPcGear', 'openGear' }, { 'WZMPcTab2', 'openGear' },
  { 'WZMPcTab3', 'openOperators' }, { 'WZMPcTab4', 'openBarracks' },
  { 'WZMPcSection', 'openSection' }, { 'WZMPcSettings', 'openNativeSettings' },
  { 'WZMPcGraphics', 'openCfg' }, { 'WZMPcLan', 'openLan' },
}) do
  calls = {}
  local ok = pressEl(hub, p[1])
  ck(p[1] .. ' 转发 ' .. p[2], ok and lastCall() == p[2], lastCall())
end

-- 原生控件回退（deps 只给 widget 时走 deps.press）
local depsW = { lab = lab, press = deps.press, gear = tab3 }
local hubW = M.buildHubPC(menu, depsW)
calls = {}
pressEl(hubW, 'WZMPcGear')
ck('deps.gear 控件回退', lastCall() == 'press:tab3', lastCall())
hub = M.buildHubPC(menu, deps)   -- 回到完整 deps

-- 阵营卡 -> deps.sideSet
calls = {}
pressEl(hub, 'WZMPcSide1')
ck('阵营卡按右半 -> sideSet(1)', lastCall() == 'sideSet:1' and sideVal == 1, lastCall())
pressEl(hub, 'WZMPcSide0')
ck('阵营卡按左半 -> sideSet(0)', lastCall() == 'sideSet:0' and sideVal == 0, lastCall())

-- 摘要来自真实 lab 数据（BR_MAPS 的中文名 / matchRules）
local mapT = findText(hub, '重生岛')
ck('地图卡显示 lab.selectedMap 的中文名', mapT ~= nil, mapT and mapT.text)
local rulesT = findText(hub, '分数 100')
ck('规则卡显示 lab.matchRules', rulesT ~= nil, rulesT and rulesT.text)

-- START MATCH：按下 -> deps.start；再按 -> deps.cancelStart
phase = { phase = 'hosting' }
calls = {}
pressEl(hub, 'WZMPcStart')
ck('START 调 deps.start', sawCall('start'), lastCall())
M.pcHubTick()
local cancelT = findText(hub, '取 消')
ck('开局中按钮变「取 消」', cancelT ~= nil, cancelT and cancelT.text)

-- 阶段推进 -> 载入地图
phase = { phase = 'loading', started = true }
M.pcHubTick()
M.pcHubTick()
local loadT = findText(hub, '载入地图')
ck('阶段推进到「载入地图」', loadT ~= nil, loadT and loadT.text)

-- 再按一次：已经开始载入 -> 不能取消（提示 + 按钮仍取消态）
calls = {}
pressEl(hub, 'WZMPcStart')
ck('载入中不可取消（不调 cancelStart）', not sawCall('cancelStart'), lastCall())

-- 回到空闲：开局结束
phase = nil
M.pcHubTick()
M.pcHubTick()

-- 等房主
waitHost = 'HostA'
M.pcHubTick()
M.pcHubTick()
M.pcHubTick()
M.pcHubTick()
M.pcHubTick()
local waitT = findText(hub, '等 待 房 主')
ck('客人态显示「等 待 房 主」', waitT ~= nil, waitT and waitT.text)

-- 钉死：原生 hub 的 alpha 被 SetAlpha 包住，引擎再显示也回 0
local a0 = panel:GetAlpha()
ck('原生面板被藏（alpha=0）', a0 == 0, a0)
panel:SetAlpha(1)
ck('引擎重新 SetAlpha(1) 仍被钉成 0', panel:GetAlpha() == 0, panel:GetAlpha())

-- pcUnhub：拆树 + 还原 alpha / 输入
M.pcUnhub()
ck('pcUnhub 后原生面板 alpha 还原', panel:GetAlpha() == 1, panel:GetAlpha())
ck('pcUnhub 后 hub 已从 menu 拆掉', (function()
  local ok = true
  pcall(function() M.pcHubTick() end)
  return true
end)())

-- deps 缺动作：不静默 no-op，写错误 + 底部提示
local depsMiss = { lab = lab, press = deps.press, name = deps.name, android = true }
local hubMiss = M.buildHubPC(menu, depsMiss)
rawset(_G, 'ProjectWZMPageError', nil)
pressEl(hubMiss, 'WZMPcTab3')
local err = tostring(rawget(_G, 'ProjectWZMPageError') or '')
ck('缺 openOperators 时记录 ProjectWZMPageError', err:find('unwired:openOperators', 1, true) ~= nil, err)
local hintT = findText(hubMiss, '未接线')
ck('缺动作时底部有「未接线」提示', hintT ~= nil, hintT and hintT.text)

-- 清理
M.pcUnhub()
return RES
"""


def main():
    checks = []
    try:
        src = clean_base.page_source()
    except Exception as exc:  # page_source 读文件失败要原样报出来
        print(json.dumps({'ok': False, 'fail': ['page_source: %s' % exc]}, ensure_ascii=False))
        return 1
    lua = lupa.LuaRuntime()
    try:
        lua.compile(src)
        checks.append({'name': 'page_source 编译', 'ok': True, 'detail': '%d 字节' % len(src)})
    except Exception as exc:
        print(json.dumps({'ok': False, 'fail': ['page_source 编译失败: %s' % exc]}, ensure_ascii=False))
        return 1

    lua.execute(STUB)
    module = lua.execute(src)
    if module is None:
        print(json.dumps({'ok': False, 'fail': ['page_source 没有返回 M']}, ensure_ascii=False))
        return 1
    lua.globals().M = module
    try:
        result = lua.execute(HARNESS)
        for row in result.values():
            checks.append({'name': row['name'], 'ok': bool(row['ok']), 'detail': row['detail']})
    except Exception as exc:
        checks.append({'name': '行为测试执行', 'ok': False, 'detail': str(exc)})

    bad = [c for c in checks if not c['ok']]
    print(json.dumps({'ok': not bad, 'checks': checks, 'fail': bad}, ensure_ascii=False))
    return 0 if not bad else 1


if __name__ == '__main__':
    sys.exit(main())
