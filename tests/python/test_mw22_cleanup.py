# -*- coding: utf-8 -*-
"""MW22 原生 UI 清理回归：旧自绘残留不得回到交付源码，树遍历不再逐节点新建闭包。"""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def source(*parts):
    with open(os.path.join(ROOT, 'src', *parts), encoding='utf-8') as f:
        return f.read()


def has_symbol(text, name):
    return re.search(r'(?<![A-Za-z0-9_])' + re.escape(name) + r'(?![A-Za-z0-9_])', text) is not None


class LegacySelfDrawCleanupTest(unittest.TestCase):
    def test_removed_hub_helpers_stay_removed(self):
        page = source('lua', 'lab_page.lua')
        for name in ('SCORE_OPTS', 'MIN_OPTS', 'START_OPTS', 'SPAWN_OPTS', 'RULE_DEFS',
                     'CFG_TABS', 'scanFind', 'pressWidget', 'hubText', 'hubRect', 'hubHit'):
            self.assertFalse(has_symbol(page, name), name)
        self.assertNotIn('pumpBotBlueprints', page)
        self.assertIn('M.buildDownloadInto = buildDownloadInto', page)

    def test_dead_old_hub_entrypoint_stays_removed(self):
        pump = source('lua', 'boot_pump.lua')
        for name in ('__labOpenPageTab', 'openTab'):
            self.assertFalse(has_symbol(pump, name), name)
        self.assertNotRegex(pump, r'(?m)^local function defer\(')
        self.assertIn("rawset(_G,'ProjectWZMLabOpenCfg',openCfg)", pump)
        self.assertNotIn('pumpBotBlueprints', pump)


class Mw22NativeHotPathTest(unittest.TestCase):
    def setUp(self):
        self.ui = source('lua', 'boot_mw2ui.lua')

    def test_removed_private_setup_experiments_stay_out(self):
        for name in ('opsScanned', 'readyN', 'attachN', 'pressOriginalWZMStart',
                     'openLocalPageFromHit', 'privateSetupWired', '__r10Hit',
                     'part_pcops.lua', 'part_pchub.lua'):
            self.assertFalse(has_symbol(self.ui, name), name)
        actions = set(re.findall(r"M\.pendingPrivateAction\s*=\s*'([^']+)'", self.ui))
        self.assertEqual(actions, {'back'})
        self.assertIn("wirePrivateControl(root,start.Button,'start')", self.ui)

    def test_tree_walk_uses_shared_pcall_trampolines(self):
        for name in ('nodeId', 'nodeType', 'nodeInfo', 'nodeFirst', 'nodeNext',
                     'nodeVisible', 'nodeShow', 'nodeHide', 'nodeAlpha0', 'nodeAlpha1'):
            self.assertIn('local function %s(w)' % name, self.ui)
        self.assertIn('local function tabCount(tm)', self.ui)
        for call in ('pcall(nodeId,w)', 'pcall(nodeType,c)', 'pcall(nodeInfo,w)',
                     'pcall(nodeFirst,w)', 'pcall(nodeFirst,parent)', 'pcall(nodeNext,c)',
                     'pcall(nodeVisible,active)', 'pcall(nodeShow,active)', 'pcall(nodeHide,L)',
                     'pcall(nodeAlpha0,w)', 'pcall(nodeAlpha1,w)', 'pcall(tabCount,tm)'):
            self.assertIn(call, self.ui)

    def test_hot_tree_walk_has_no_per_node_accessor_closures(self):
        stale = (
            'pcall(function() return w.id end)',
            'pcall(function() return c.id end)',
            'pcall(function() return c._typeName end)',
            'pcall(function() return w._operatorInfo end)',
            'pcall(function() return w:getFirstChild() end)',
            'pcall(function() return parent:getFirstChild() end)',
            'pcall(function() return c:getNextSibling() end)',
            'pcall(function() return active:IsVisible() end)',
            'pcall(function() return LUI.TabManager.GetNumTabs(tm) end)',
            "for _,k in ipairs({'PleaseWait','MobileEventCountdownPanel'})",
        )
        for form in stale:
            self.assertNotIn(form, self.ui)

    def test_main_menu_wires_system_buttons(self):
        start = self.ui.index('local function attach(top)')
        end = self.ui.index('function M.setScale', start)
        self.assertIn('wireSystemButtons(root)', self.ui[start:end])
        active = self.ui.index("if M.state=='active' then", self.ui.index("if top.name~='MainMenuMobile' then"))
        pending = self.ui.index('if M.pendingSystem then', active)
        self.assertIn('wireSystemButtons(M.root)', self.ui[active:pending])

    def test_private_start_leaves_first_then_uses_existing_local_entry(self):
        start = self.ui.index('local function wirePrivate(root)')
        end = self.ui.index('local function leavePrivateLobby', start)
        private = self.ui[start:end]
        self.assertIn("wirePrivateControl(root,start.Button,'start')", private)
        self.assertNotIn(':IsEnabled()', private)
        control = self.ui[self.ui.index('local function wirePrivateControl'):start]
        self.assertIn("bindPointer('touch','touchbegin','touchmove','touchend')", control)
        ticking = self.ui[self.ui.index("if M.state=='active' and M.page=='PrivateMatchLobby'"):
                          self.ui.index('local ok,top=Lab.top()')]
        self.assertIn("fn=rawget(G,'ProjectWZMLanStart')", ticking)
        self.assertIn('tonumber(members)~=1', ticking)
        self.assertIn("local modeFn=rawget(G,'ProjectWZMModeOK')", ticking)
        self.assertIn('M.pendingPrivateStart={map=sel.selectedMap', ticking)
        self.assertIn('if M.pendingPrivateStart then leavePrivateLobby() end', ticking)
        self.assertNotIn('pcall(fn,M.pageView)', ticking)
        self.assertNotIn('MP_COMMON.StartPrivateMatch', ticking)
        attaching = self.ui[self.ui.index('local function attach(top)'):self.ui.index('local function consumePrivateStart')]
        self.assertNotIn('pcall(fn,menu)', attaching)
        self.assertIn('consumePrivateStart(top)', self.ui[self.ui.index('local ok,top=Lab.top()'):])
        # 私有栈内直接起局的风险已撤回：boot_match 仍只接受经验证的手游大厅流程。
        match = source('lua', 'boot_match.lua')
        self.assertNotIn('nativePrivate', match)
        self.assertIn('if not top or not top.menu or top.name~="MainMenuMobile" then return end', match)
        self.assertIn('if state.button~=button then', match)

    def test_private_lobby_keeps_native_scene_and_character_callbacks(self):
        start = self.ui.index('openPrivateLobby=function()')
        end = self.ui.index('M.openPrivateLobby=openPrivateLobby', start)
        lobby = self.ui[start:end]
        self.assertIn("L.FlowManager.RequestAddMenu,'PrivateMatchLobby'", lobby)
        self.assertNotIn('df.Attach', lobby)
        self.assertNotIn('DeferredFence.Attach=', lobby)
        self.assertNotIn('Mw22PrivateBackdrop', self.ui)

    def test_operator_binding_keeps_incremental_scan_and_resets_on_tab_change(self):
        start = self.ui.index('local function wireOperators(root)')
        end = self.ui.index('local function wirePrivate(root)', start)
        ops = self.ui[start:end]
        # 真机干员页先绑到36，动态刷新后增到42；同一页必须继续补绑，不能在首批成功后冻结。
        self.assertIn('(M.wiredOpsCount or 0)>=42', ops)
        self.assertNotIn('M.wiredOpsWidget', self.ui)
        focus = self.ui[self.ui.index('focusTab=function(idx,input)'):self.ui.index('local function wirePlayRows(root)')]
        self.assertIn('M.wiredOps={}\n  M.wiredOpsCount=0', focus)

    def test_tab_focus_refreshes_refs_and_reads_back_native_index(self):
        start = self.ui.index('focusTab=function(idx,input)')
        end = self.ui.index('local function wirePlayRows(root)', start)
        body = self.ui[start:end]
        self.assertIn('pcall(tabCurrent,tm)', body)
        self.assertLess(body.index('holdRefs()'), body.index('selectNativeTab(tm,idx,input)'))
        self.assertNotIn('M.tabIndex=idx', body)
        self.assertIn('if after>=0 then M.tabIndex=after end', body)
        self.assertIn('return ok and after==idx', body)

    def test_play_rows_are_scanned_before_marking_wired(self):
        start = self.ui.index('local function wirePlayRows(root)')
        end = self.ui.index('local function hideMobile', start)
        rows = self.ui[start:end]
        self.assertNotIn('if M.wiredPlayRoot==root then return 0 end', rows)
        self.assertIn('if type(bt)==\'userdata\' and not M.wiredPlay[bt] then', rows)
        self.assertIn('M.wiredPlay[bt]=true', rows)
        attach = self.ui[self.ui.index('local function attach(top)'):self.ui.index('function M.setScale')]
        self.assertNotIn('M.wiredPlayRoot=root', attach)

    def test_mw22_main_content_keeps_old_scale_and_only_header_is_tuned(self):
        self.assertIn('tabIndex=0,scale=1.18}', self.ui)
        design = self.ui[self.ui.index('local function applyDesignScale()'):self.ui.index('local function restoreDesignScale()')]
        self.assertIn('mult>1.6 then mult=1.6', design)
        self.assertIn("rawset(G,'_1080p',base*mult)", design)
        header = self.ui[self.ui.index('local function tuneHeader(root,loadout)'):self.ui.index('local leaveNativeScope')]
        self.assertNotIn('tabs:SetScale(', header)
        for token in ('tabs:setPriority(1900)', 'outer.MenuTitle:SetScale(',
                      'outer.BackButtonArrow:SetScale(', 'gp:SetScale(',
                      'gp:SetLeft(a.left+dx)', 'gp:SetRight(a.right+dx)',
                      'tuned[outer]', 'outer:SetupBackButton(0)'):
            self.assertIn(token, header)
        self.assertNotIn('root:SetScale', header)
        attach_body = self.ui[self.ui.index('local function attach(top)'):self.ui.index('function M.setScale(s)')]
        self.assertIn('tuneHeader(root)', attach_body)
        self.assertIn('wireLoadout(root)', attach_body)

    def test_native_loadout_uses_scoped_desktop_conditions_and_lazy_preload(self):
        self.assertIn('local leaveNativeScope', self.ui)
        scope = self.ui[self.ui.index('local function enterDesktopScope()'):self.ui.index('local function setMutable')]
        self.assertIn('M.scopeSaved[k]=C[k]', scope)
        for key in ('IsLastInputKeyboardMouse', 'IsLastInputMouseNavigation', 'IsKBMActiveInputMethodForPrompts'):
            self.assertNotIn('L.' + key + '=', self.ui)
        opener = self.ui[self.ui.index('openNativeLoadout=function()'):self.ui.index('local function attach(top)')] if 'openNativeLoadout=function()' in self.ui else self.ui[self.ui.index('local function openNativeLoadout()'):self.ui.index('local function attach(top)')]
        for token in ("'loadoutoverview'", "'attachmentselect'", "refs[n]=3", 'enterDesktopScope()',
                      'GH.GetGunsmithMaxCategories=function() return 10 end', 'GS.maxCategories=11',
                      'pcall(handler,btn,', "M.lastLoadout='open:LoadoutOverview'", 'leaveNativeScope()'):
            self.assertIn(token, opener)
        self.assertNotIn('RequestAddMenu=', self.ui)
        self.assertNotIn('SetButtonDisabled(false)', opener)

    def test_edit_loadout_handler_runs_only_after_original_was_captured(self):
        wire = self.ui[self.ui.index('local function wireLoadout(root)'):self.ui.index('local function wireOperators(root)')]
        self.assertIn("local orig=type(hh)=='table' and hh.button_action or nil", wire)
        self.assertIn('M.loadoutButton=w;M.loadoutHandler=orig', wire)
        self.assertIn('M.pendingLoadout=true', wire)
        tick = self.ui[self.ui.index('if M.pendingLoadout then'):self.ui.index("if M.page=='PrivateMatchLobby' then")]
        self.assertIn('openNativeLoadout()', tick)

    def test_tab_navigation_uses_native_elements_without_scanning_root(self):
        body = self.ui[self.ui.index('local function makeTabRoute'):self.ui.index('local function wirePrivate(root)')]
        self.assertIn('tm._tabElements', body)
        self.assertIn('route.buttons[i]~=parent', body)
        self.assertNotIn('findId(', body)
        self.assertNotIn('LUI.TabManager.FocusTab=', self.ui)
        self.assertIn('wireTabs(root,true)', self.ui)
        self.assertIn('takeTab(wireTabs(M.root))', self.ui)
        self.assertIn('focusTab(input.idx,input)\n    wireTabs(M.root)', self.ui)


if __name__ == '__main__':
    unittest.main()
