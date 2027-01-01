# -*- coding: utf-8 -*-
"""BR 地图选择双状态：lab.brMap 与 lab_page 的 st.map / lab.selectedMap 必须同源。

在 lupa 里跑 clean_base.page_source() 的真实页：点 BR 页的地图行、回岛、再点地图卡，
检查 selectedMap/brMap/brCounts 都一致。也盯住 verdansk-gate 结构化日志的字段。
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)
if os.path.join(ROOT, 'tools') not in sys.path:
    sys.path.insert(0, os.path.join(ROOT, 'tools'))

try:
    import lupa
except ImportError:
    lupa = None


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding='utf-8') as f:
        return f.read()


class BrMapSelectionSourceTest(unittest.TestCase):
    def test_two_way_sync_wiring(self):
        page = read('src', 'lua', 'lab_page.lua')
        self.assertEqual(page.count('function selectMap('), 1)
        self.assertIn('  local function selectMap(ref)', page)
        self.assertIn('  local function saveBrCount()', page)
        self.assertIn("if st.game == 'br' and brInfo(st.map) then lab.brMap = st.map end", page)
        self.assertIn('selectMap(ref) commit() syncAll()', page)
        self.assertIn('selectMap(BR_MAPS[1].ref)', page)
        self.assertIn('local ref = lab.brMap', page)
        self.assertIn("lab.brCountForMap(ref) or n or (ref == 'mp_mgl_verdansk' and 32 or 48)", page)
        self.assertNotIn('brBotsAlly', page)
        self.assertNotIn('brBotsEnemy', read('src', 'lua', 'part_br.lua'))
        self.assertNotIn("_G.selectMap", page)
        self.assertNotIn("rawset(_G, 'selectMap'", page)

    def test_gate_log_contract(self):
        boot = read('src', 'lua', 'boot_match.lua')
        self.assertIn("gate[#gate+1]='type='..ptype..',status='..pstatus..',tot='..tot..',got='..got..',index='..index", boot)
        self.assertIn("rawset(_G,'ProjectWZMVerdanskLog',table.concat(gate,'|'))", boot)
        self.assertIn('if pstatus==5 then installed=true end', boot)
        self.assertNotIn('pack.status>=3', boot)
        js = read('src', 'js', 'br_infil.js')
        self.assertIn("result.indexOf('verdansk-gate:')===0", js)
        self.assertIn('br-verdansk-gate', js)
        near = js[js.index('br-verdansk-gate') - 900:js.index('br-verdansk-gate') + 1200]
        for k in ('ready', 'type', 'status', 'tot', 'got', 'index', 'packs'):
            self.assertIn(k, near)


LAB_SETUP = r'''
local lab = {
  rendererOptions = {}, matchRules = {}, combat = {}, mapPacks = {},
  selectedMap = 'mp_mgl_escape4', gameMode = 'br', pageTab = 'basic',
  squadSize = 2, botDifficulty = 0, thirdPerson = false, side = 2, threadOpt = 0,
  friendlyBots = 5, enemyBots = 6,
  brCounts = { mp_mgl_escape4 = 64, mp_mgl_verdansk = 16 },
  selectedBRCount = function()
    local l = rawget(_G, 'ProjectWZMLocalCustomization')
    return l.brCounts[l.selectedMap] or 48
  end,
}
rawset(_G, 'ProjectWZMLocalCustomization', lab)
'''

PROBE = r'''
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
  return nil
end
local function press(id)
  local e = findEl(menu, id)
  if not e then return false end
  e:processEvent({ name = 'button_action' })
  return true
end
local lab = rawget(_G, 'ProjectWZMLocalCustomization')
ck('build 后 brMap=selectedMap', lab.brMap == 'mp_mgl_escape4' and lab.selectedMap == 'mp_mgl_escape4', tostring(lab.brMap))
ck('BR 页有佛丹斯科按钮', press('brmap_mp_mgl_verdansk'))
ck('BR 页选佛丹斯克 → selectedMap', lab.selectedMap == 'mp_mgl_verdansk', tostring(lab.selectedMap))
ck('BR 页选佛丹斯克 → brMap', lab.brMap == 'mp_mgl_verdansk', tostring(lab.brMap))
ck('BR 页选佛丹斯克 → brCounts.verdansk 恢复 16', lab.brCounts.mp_mgl_verdansk == 16, tostring(lab.brCounts.mp_mgl_verdansk))
ck('BR 页选佛丹斯克 → 岛人数保存 64', lab.brCounts.mp_mgl_escape4 == 64, tostring(lab.brCounts.mp_mgl_escape4))
ck('BR 页选佛丹斯克 → selectedBRCount()=16', lab.selectedBRCount() == 16, tostring(lab.selectedBRCount()))
ck('BR 页有回岛按钮', press('brmap_mp_mgl_escape4'))
ck('BR 页回岛 → selectedMap', lab.selectedMap == 'mp_mgl_escape4', tostring(lab.selectedMap))
ck('BR 页回岛 → brMap', lab.brMap == 'mp_mgl_escape4', tostring(lab.brMap))
ck('BR 页回岛 → 人数恢复 64', lab.brCounts.mp_mgl_escape4 == 64, tostring(lab.brCounts.mp_mgl_escape4))
ck('BR 页回岛 → 佛丹斯克仍 16', lab.brCounts.mp_mgl_verdansk == 16, tostring(lab.brCounts.mp_mgl_verdansk))
ck('切到地图页', press('ptab_map'))
ck('地图卡片：佛丹斯科卡存在', press('map_mp_mgl_verdansk'))
ck('地图卡片选佛丹斯科 → selectedMap', lab.selectedMap == 'mp_mgl_verdansk', tostring(lab.selectedMap))
ck('地图卡片选佛丹斯科 → brMap', lab.brMap == 'mp_mgl_verdansk', tostring(lab.brMap))
ck('地图卡片选佛丹斯科 → 人数 16', lab.brCounts.mp_mgl_verdansk == 16, tostring(lab.brCounts.mp_mgl_verdansk))
ck('地图卡片选佛丹斯科 → 岛人数仍 64', lab.brCounts.mp_mgl_escape4 == 64, tostring(lab.brCounts.mp_mgl_escape4))
ck('地图卡片：重生岛卡存在', press('map_mp_mgl_escape4'))
ck('地图卡片回岛 → selectedMap', lab.selectedMap == 'mp_mgl_escape4', tostring(lab.selectedMap))
ck('地图卡片回岛 → brMap', lab.brMap == 'mp_mgl_escape4', tostring(lab.brMap))
ck('地图卡片回岛 → 人数 64', lab.brCounts.mp_mgl_escape4 == 64, tostring(lab.brCounts.mp_mgl_escape4))
ck('切多人', press('game_mp'))
ck('切多人 → selectedMap 为 MP 图', lab.selectedMap == 'mp_mgl_rust', tostring(lab.selectedMap))
ck('切多人 → brMap 不被改成 MP 图', lab.brMap == 'mp_mgl_escape4', tostring(lab.brMap))
ck('切回大逃杀', press('game_br'))
ck('切回大逃杀 → selectedMap=escape4', lab.selectedMap == 'mp_mgl_escape4', tostring(lab.selectedMap))
ck('切回大逃杀 → 岛人数仍 64', lab.brCounts.mp_mgl_escape4 == 64, tostring(lab.brCounts.mp_mgl_escape4))
ck('页面没有 ProjectWZMPageError', rawget(_G, 'ProjectWZMPageError') == nil, tostring(rawget(_G, 'ProjectWZMPageError')))
return RES
'''


@unittest.skipUnless(lupa is not None, 'needs lupa')
class BrMapSelectionBehaviorTest(unittest.TestCase):
    def run_page(self, probe):
        import clean_base
        from tests.python.test_match_options_ui import STUB
        lua = lupa.LuaRuntime()
        lua.execute(STUB)
        lua.globals().M = lua.execute(clean_base.page_source())
        lua.execute(LAB_SETUP)
        lua.execute(PROBE[:PROBE.index("ck('build 后")] + probe)

    def test_verdansk_total_presets_save_per_map(self):
        self.run_page(r"""
          menu=M.build(0)
          assert(press('brmap_mp_mgl_verdansk'))
          for _,n in ipairs({32,48,64,96}) do
            assert(press('brc_'..n), 'missing preset '..n)
            assert(lab.selectedBRCount()==n and lab.brCounts.mp_mgl_verdansk==n)
          end
          assert(press('brmap_mp_mgl_escape4'))
          assert(press('brc_96') and lab.selectedBRCount()==64)
          assert(press('ptab_map'))
          assert(lab.brCounts.mp_mgl_escape4==64)
          assert(press('map_mp_mgl_verdansk') and lab.selectedBRCount()==96)
        """)

    def test_live_limits_and_first_visit_from_island(self):
        page = read('src', 'lua', 'boot_page.lua')
        limits = page[page.index("rawset(_G,'ProjectWZMBRBots'"):page.index('local function isMP()', page.index('local defaultBRCounts='))]
        self.run_page(limits + r"""
          lab.brCounts = {mp_mgl_escape4=32}
          menu=M.build(0)
          assert(not findEl(menu,'brally_plus') and not findEl(menu,'brenemy_minus'))
          assert(press('brc_64') and lab.selectedBRCount()==32)
          assert(press('brc_48') and lab.selectedBRCount()==48)
          assert(press('brmap_mp_mgl_verdansk') and lab.selectedBRCount()==32)
          assert(press('brc_96') and lab.selectedBRCount()==96)
          assert(press('brmap_mp_mgl_escape4') and lab.selectedBRCount()==48)
          assert(press('brc_32') and lab.selectedBRCount()==32)
          menu=M.build(0)
          assert(press('brmap_mp_mgl_verdansk') and lab.selectedBRCount()==96)
          assert(lab.brCounts.mp_mgl_escape4==32 and not ProjectWZMPageError)
        """)

    def test_pc_focus_tracks_current_choice_without_triggering_actions(self):
        self.run_page("""
          lab.uiStyle='pc'
          local button=LUI.UIButton.new
          local native=0
          LUI.UIButton.new=function()
            local e=button()
            e:registerEventHandler('button_over',function() native=native+1 end)
            return e
          end
          menu=M.build(0)
          local tab=findEl(menu,'ptab_map')
          local selected=findEl(menu,'ptab_basic').children[1].rgb
          local fill=tab.children[1]
          local rest=fill.rgb
          tab:processEvent({name='button_over'})
          assert(native==1 and fill.rgb~=rest and fill.rgb~=selected)
          assert(not findEl(menu,'lab_local_panel_map'))
          assert(press('ptab_map') and fill.rgb~=selected)
          tab:processEvent({name='button_up'})
          assert(fill.rgb==selected)
          local card=findEl(menu,'map_mp_mgl_verdansk')
          local border,pic=card.children[1],card.children[4]
          local alpha=pic.alpha
          card:processEvent({name='button_over'})
          assert(native==2 and pic.alpha>alpha and lab.selectedMap=='mp_mgl_escape4')
          card:processEvent({name='button_disable'})
          assert(border.rgb==rest and pic.alpha==alpha)
          assert(press(card.id) and lab.selectedMap=='mp_mgl_verdansk')
          assert(border.rgb==selected and not ProjectWZMPageError)
        """)

    def test_advanced_focus_survives_selection_and_returns_to_local_page(self):
        self.run_page("""
          lab.uiStyle='pc'
          menu=M.build(0)
          local host=menu
          assert(press('advanced_options'))
          host.wait.onComplete()
          menu=host.__labPageLayer
          local selected=findEl(menu,'setv_tab_display').children[1].rgb
          local tab=findEl(menu,'setv_tab_detail')
          local fill=tab.children[1]
          local rest=fill.rgb
          tab:processEvent({name='button_over'})
          assert(fill.rgb~=rest and fill.rgb~=selected)
          assert(press(tab.id))
          tab:processEvent({name='button_up'})
          assert(fill.rgb==selected)
          local up=findEl(menu,'setv_scroll_up_detail')
          local down=findEl(menu,'setv_scroll_down_detail')
          assert(up and down)
          up:processEvent({name='button_over'});assert(up.children[1].rgb==rest)
          assert(press(down.id) and up.children[1].rgb==selected)
          up:processEvent({name='button_over'});assert(press(up.id))
          assert(up.children[1].rgb==rest)
          assert(press('setv_done'))
          host.wait.onComplete()
          assert(not host.__labPageLayer and not ProjectWZMPageError)
          assert(findEl(host,'lab_local_panel_basic'):IsVisible())
        """)

    def test_unavailable_map_opens_download_without_changing_the_match(self):
        self.run_page("""
          lab.uiStyle='pc'
          menu=M.build(0)
          assert(press('ptab_map') and press('game_mp'))
          local current=lab.selectedMap
          assert(press('map_mp_mgl_shipment_iw9') and menu.wait)
          menu.wait.onComplete()
          assert(findEl(menu,'lab_local_panel_download') and lab.selectedMap==current)
          assert(not ProjectWZMPageError)
        """)

    def test_mobile_keeps_original_button_colors_and_handlers(self):
        self.run_page("""
          lab.uiStyle='mobile'
          menu=M.build(0)
          local tab=findEl(menu,'ptab_basic')
          assert(tab.children[1].rgb==0xc7a03a and not tab.events.button_over)
          assert(press('ptab_map'))
          assert(not findEl(menu,'map_mp_mgl_verdansk').events.button_over)
        """)

    def test_private_entry_uses_mp_and_closes_its_own_layer(self):
        import clean_base
        from tests.python.test_match_options_ui import STUB
        lua = lupa.LuaRuntime()
        lua.execute(STUB)
        lua.globals().M = lua.execute(clean_base.page_source())
        lua.execute(LAB_SETUP)
        lua.execute("""
          local lab=ProjectWZMLocalCustomization
          lab.uiStyle='pc'
          ProjectWZMMPModes={{ref='war',name='War'},{ref='dom',name='Dom'}}
          MenuBuilder.LoadFile=function() end
          FenceGroups={}
          reopened, closed=0,0
          LUI.FlowManager.RequestAddMenu=function() reopened=reopened+1 end
          menu=M.build(0,'basic',function() closed=closed+1 end)
        """)
        lua.execute(PROBE[:PROBE.index("ck('build 后")] + """
          assert(press('gm_dom') and lab.mpMode=='dom' and lab.gameMode=='mp')
          assert(press('done') and closed==1 and reopened==0 and not ProjectWZMPageError)
          menu=M.build(0)
          assert(press('done') and closed==1 and reopened==1)
        """)

    def test_br_row_map_and_map_card_round_trip(self):
        import clean_base
        from tests.python.test_match_options_ui import STUB
        lua = lupa.LuaRuntime()
        lua.execute(STUB)
        module = lua.execute(clean_base.page_source())
        lua.globals().M = module
        lua.execute(LAB_SETUP)
        lua.execute('menu = M.build(0)')
        rows = lua.execute(PROBE)
        checks = [(r['name'], bool(r['ok']), str(r['detail'])) for r in rows.values()]
        self.assertTrue(checks)
        bad = [c for c in checks if not c[1]]
        self.assertEqual(bad, [], '\n'.join('%s (%s)' % (n, d) for n, _, d in bad))

    def test_home_layer_opens_requested_tab_without_forcing_mp(self):
        import clean_base
        from tests.python.test_match_options_ui import STUB
        lua = lupa.LuaRuntime()
        lua.execute(STUB)
        lua.globals().M = lua.execute(clean_base.page_source())
        lua.execute(LAB_SETUP)
        lua.execute(PROBE[:PROBE.index("ck('build 后")] + """
          lab.uiStyle='pc'
          local owner=__mkEl('MPMainMenu')
          for _,tab in ipairs({'map','lan'}) do
            assert(M.openHomeLayer(owner,tab))
            menu=owner.__labPageLayer
            assert(findEl(menu,'lab_local_panel_'..tab))
            assert(lab.selectedMap=='mp_mgl_escape4' and lab.gameMode=='br')
            assert(press('done') and not ProjectWZMPageError)
            owner.wait.onComplete();assert(not owner.__labPageLayer)
          end
        """)

    def test_private_page_releases_panels_and_their_live_updates(self):
        import clean_base
        from tests.python.test_match_options_ui import STUB
        lua = lupa.LuaRuntime()
        lua.execute(STUB)
        lua.globals().M = lua.execute(clean_base.page_source())
        lua.execute(LAB_SETUP)
        lua.execute("""
          local new=__mkEl
          local live=0
          function __mkEl(kind)
            live=live+1
            assert(live<250, 'LUI test pool exhausted')
            local e=new(kind)
            local close=e.closeTree
            e.closeTree=function(self) close(self); live=live-1 end
            return e
          end
          local function find(node,id)
            if node.id==id then return node end
            for _,child in ipairs(node.children) do
              local found=find(child,id)
              if found then return found end
            end
          end
          local owner=__mkEl('private')
          local lobbyControl=__mkEl('lobby')
          owner:addElement(lobbyControl)
          assert(M.openSelectionLayer(owner,'map'))
          local page=owner.__labPageLayer
          local function press(id)
            assert(find(page,id),id):processEvent({name='button_action'})
            assert(not ProjectWZMPageError,ProjectWZMPageError)
          end
          local map=find(page,'lab_local_panel_map')
          assert(map and not find(page,'lan_scan') and lobbyControl.visible==false)
          press('ptab_join')
          assert(map.closed and not find(page,'lab_local_panel_map'))
          assert(find(page,'lan_scan') and type(ProjectWZMLanPageTick)=='function')
          local join=find(page,'lab_local_panel_join')
          press('ptab_lan')
          local lan=find(page,'lab_local_panel_lan')
          assert(join.closed and lan and type(ProjectWZMLanPageTick)=='function')
          press('ptab_download')
          assert(lan.closed and not ProjectWZMLanPageTick)
          assert(type(ProjectWZMDownloadTick)=='function')
          press('ptab_basic')
          press('ptab_adv')
          press('ptab_match')
          assert(find(page,'lab_local_panel_match') and not ProjectWZMDownloadTick)
          press('ptab_map')
          assert(find(page,'lab_local_panel_map')~=map and owner.__labPageLayer==page)
          press('done'); owner.wait.onComplete()
          assert(page.closed and owner.__labPageLayer==nil and lobbyControl.visible==true)
          assert(live<=4,live)
        """)

    def test_lupa_compiles_page_and_boot(self):
        import clean_base
        lua = lupa.LuaRuntime()
        lua.compile(clean_base.page_source())
        lua.compile(clean_base.boot_source())


if __name__ == '__main__':
    unittest.main(verbosity=2)
