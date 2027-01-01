"""Run the real menu tick with a minimal native widget and FlowManager model."""
from pathlib import Path
import unittest

from lupa import LuaRuntime


UI = (Path(__file__).resolve().parents[2] / 'src/lua/boot_mw2ui.lua').read_text(encoding='utf8')


class MenuFlow(unittest.TestCase):
    def setUp(self):
        self.vm = LuaRuntime()
        self.run_lua = self.vm.execute
        self.run_lua("""
          local originalType=type
          function type(v)
            if originalType(v)=='table' and rawget(v,'widget') then return 'userdata' end
            return originalType(v)
          end
          function noop() end
          function node(id)
            return {widget=true,id=id,getFirstChild=function(s) return s.child end,
                    getNextSibling=function(s) return s.next end,addElement=noop,
                    registerEventHandler=function(s,k,h) s.m_eventHandlers[k]=h end,
                    m_eventHandlers={},SetAnchorsAndPosition=noop,setPriority=noop,
                    SetScale=function(s) s.scales=(s.scales or 0)+1 end,
                    SetVisible=noop,SetAlpha=noop,SetHandleTouchInput=noop,SetHandleMouse=noop}
          end
          main=node('MainMenuMobile')
          top={name=main.id,menu=main,onTop=true}
          fm=node('fm')
          fm.menuInfoStack={{name='PrivateMatchLobby',menu=node('private')}}
          fm.RefreshStack=noop
          fm.AutomaticNavigationFrame=noop
          LUI={FlowManager={GetFlowManager=function() return fm end,RequestLeaveMenuByName=noop,GetScopedData=noop},
               TabManager={GetCurrentTabIndex=function(t) return t.index or 0 end,
                           GetNumTabs=function() return 0 end}}
          local ctors,refs={mpmainmenu=noop},{}
          MenuBuilder={LoadFile=noop,BuildRegisteredType=function(name)
            local ctor=ctors.mpmainmenu
            refs.mpmainmenu=3
            local root=node(name)
            root.MainMenuTabs=node('MainMenuTabs')
            root.MainMenuTabs.Tabs=node('Tabs')
            if buildHome then buildHome(root) end
            return root
          end}
          pageModule={}
          Lab={tick={add=function(_,fn) tick=fn end},top=function() return true,top end,
               pageModule=function() return pageModule end}
          ProjectWZMLocalCustomization={uiStyle='pc',selectedMap='test',mpMode='war'}
          CoD={StatsGroup={RankedLoadouts=3,PrivateLoadouts=4,WZRankedLoadouts=6}}
          function stockLoadoutGroup()
            if CONDITIONS and CONDITIONS.IsPC and CONDITIONS.IsPC() then return CoD.StatsGroup.PrivateLoadouts end
            return CoD.StatsGroup.WZRankedLoadouts
          end
          LOADOUT={GetLoadoutStatsGroup=stockLoadoutGroup}
          ProjectWZMMPMaps={{ref='test'}}
          ProjectWZMMatchStart={phase='idle',gen=0}
          ProjectWZMModeOK=function() return true end
          starts=0
          members=1
          ready=true
          Lobby={GetCurrentNumLobbyMembers=function() return members end}
          DataSources={frontEnd={frontend3D={isSceneRenderable={GetValue=function() return ready end}}}}
          function ProjectWZMLanStart(menu)
            assert(menu==main and #fm.menuInfoStack==0 and ready)
            starts=starts+1
            ProjectWZMMatchStart.phase='hosting'
            ProjectWZMMatchStart.gen=ProjectWZMMatchStart.gen+1
            return true
          end
        """)
        self.run_lua(UI)
        self.run_lua("""
          M=__labMw22Ui
          M.page='PrivateMatchLobby'
          M.pageView=fm.menuInfoStack[1].menu
          M.state='active'
          function leave(action)
            M.pendingPrivateAction=action
            tick()
            assert(M.recovering and starts==0)
            tick()
            assert(starts==0)
            fm.menuInfoStack={}
            tick()
            tick()
            assert(M.state=='active' and starts==0)
          end
        """)

    def test_start_only_once_after_stack_rebuild_and_scene_ready(self):
        self.run_lua("""
          leave('start')
          ready=false; tick(); assert(starts==0)
          ready=true; top.opening=true; tick(); assert(starts==0)
          top.opening=false; tick(); assert(starts==1)
          ProjectWZMMatchStart.phase='idle'
          tick(); assert(starts==1 and not M.pendingPrivateStart)
        """)

    def test_back_and_changed_context_cannot_launch(self):
        for action, change in [('back',''), ('start','members=2'),
                               ('start',"ProjectWZMLocalCustomization.mpMode='dm'"),
                               ('start',"ProjectWZMMatchStart.phase='busy'")]:
            with self.subTest(action=action, change=change):
                self.setUp()
                self.run_lua(f"leave('{action}')\n{change}\ntick(); assert(starts==0 and not M.pendingPrivateStart)")

    def test_stuck_private_stack_never_starts(self):
        self.run_lua("""
          M.pendingPrivateAction='start'
          for i=1,35 do tick() end
          assert(starts==0 and not M.pendingPrivateStart)
          fm.menuInfoStack={}
          tick(); tick(); tick(); assert(starts==0)
        """)

    def test_stuck_main_scene_cancels_start_without_a_late_launch(self):
        self.run_lua("""
          leave('start')
          ready=false
          for i=1,65 do tick() end
          ready=true; tick()
          assert(starts==0 and not M.pendingPrivateStart and M.lastPrivateStart=='start:scene-timeout')
        """)

    def test_private_start_with_br_selection_opens_map_picker_without_autostart(self):
        self.run_lua("""
          local lab=ProjectWZMLocalCustomization
          lab.selectedMap='mp_mgl_escape4'
          lab.mpMode='br'
          local opens=0
          pageModule.openSelectionLayer=function(owner,tab)
            assert(tab=='map' and owner==M.pageView and #fm.menuInfoStack==1)
            lab.selectedMap='test'; lab.mpMode='war'
            opens=opens+1
            return true
          end
          M.pendingPrivateAction='start'
          tick(); tick(); assert(opens==1 and starts==0 and not M.pendingPrivateStart)
        """)

    def test_private_choice_keeps_the_lobby_and_only_runs_when_solo(self):
        for control, tab in [('GameSetupButton','map'),('ModesButton','basic')]:
            with self.subTest(control=control):
                self.setUp()
                self.run_lua(f"""
                  local count=0
                  pageModule.openSelectionLayer=function(owner,tab)
                    assert(tab=='{tab}' and owner==M.pageView and fm.menuInfoStack[1].menu==owner)
                    count=count+1
                    return true
                  end
                  local v=M.pageView
                  v.MainMenuTabs=node('MainMenuTabs')
                  v.MainMenuTabs.Tabs=node('Tabs')
                  v.child=node('{control}')
                  tick()
                  members=2
                  v.child.m_eventHandlers.touchend(v.child,{{name='touchend'}})
                  tick(); assert(not M.recovering and not M.pendingChoice)
                  members=1
                  v.child.m_eventHandlers.touchbegin(v.child,{{name='touchbegin',id=1,inside=true}})
                  v.child.m_eventHandlers.touchend(v.child,{{name='touchend',id=1,inside=true}})
                  tick(); tick(); assert(not M.recovering and count==1 and starts==0)
                """)

    def test_private_start_uses_native_button_and_waits_for_a_valid_press(self):
        self.run_lua("""
            local v=M.pageView
            local parent=node('StartButton')
            local b=node('Button')
            v.MainMenuTabs=node('MainMenuTabs')
            v.MainMenuTabs.Tabs=node('Tabs')
            v.child=parent
            parent.child=node('GameModeIcon')
            parent.Button=b
            local stock=0
            b.m_eventHandlers.button_action=function() stock=stock+1 end
            tick()
            local h=b.m_eventHandlers
            local e={name='touchbegin',id=1,x=1,y=1,inside=true}
            local u={name='touchend',id=1,x=1,y=1,inside=true}
            members=2
            h.button_action(b,{name='button_action'})
            assert(stock==1 and not M.pendingPrivateAction)
            members=1
            h.touchend(b,u)
            assert(not M.pendingPrivateAction)
            h.touchbegin(b,e)
            h.touchmove(b,{name='touchmove',id=1,x=40,y=40,inside=true})
            h.touchend(b,u)
            assert(not M.pendingPrivateAction)
            h.touchbegin(b,e)
            h.touchcancel(b,{name='touchcancel',id=1})
            h.touchend(b,u)
            assert(not M.pendingPrivateAction)
            h.mousedown(b,{name='mousedown',x=1,y=1,inside=true})
            h.mouseup(b,{name='mouseup',x=2,y=1,inside=true})
            assert(M.pendingPrivateAction=='start')
            M.pendingPrivateAction=nil
            h.button_action(b,{name='button_action'})
            assert(M.pendingPrivateAction=='start' and stock==1)
            tick()
            assert(M.recovering and starts==0 and stock==1)
        """)

    def test_private_system_buttons_open_layers_on_current_lobby(self):
        self.run_lua("""
          local v=M.pageView
          local opens=0
          pageModule.openSelectionLayer=function(owner,tab)
            assert(owner==v and tab=='basic')
            opens=opens+1; return true
          end
          pageModule.openSettingsLayer=function(owner)
            assert(owner==v)
            opens=opens+1; return true
          end
          M.pendingSystem='settings'; tick()
          M.pendingSystem='advanced'; tick()
          assert(opens==2 and M.pageView==v and not M.recovering)
        """)

    def test_reused_and_rebuilt_menu_widgets_follow_current_data(self):
        self.run_lua("""
          leave('back')
          local tabs=M.root.MainMenuTabs
          local play=node('PlayMenu')
          local b=node('playlist')
          local row={_buttons={b},_rowData={{playlistRef='privatematch'}}}
          play._rows={row}; tabs.activeTabWidget=play
          tick()
          local hits=0
          row._rowData={{playlistRef='war',buttonAction=function() hits=hits+1 end}}
          b.m_eventHandlers.button_action(b,{})
          assert(hits==1 and not M.pendingPrivate)
          local ops=node('Operators')
          local op=node('ButtonOperatorSelect1')
          ops.child=op; op._operatorInfo={ref='one'}
          M.tabIndex=2; tabs.activeTabWidget=ops
          for i=1,5 do tick() end
          op._operatorInfo={ref='two'}
          op.m_eventHandlers.button_action(op,{})
          assert(M.pendingEquip.ref=='two')
          M.pendingEquip=nil
          local function weapons()
            local w=node('Weapons')
            w.EditLoadoutButton=node('EditLoadoutButton')
            w.EditLoadoutButton.m_eventHandlers.button_action=function() return w end
            return w
          end
          M.tabIndex=1
          local a,c=weapons(),weapons()
          for _,w in ipairs({a,c,a}) do
            tabs.activeTabWidget=w; tick()
            assert(M.loadoutButton==w.EditLoadoutButton and M.loadoutHandler()==w)
          end
          c.EditLoadoutButton.m_eventHandlers.button_action(nil,{})
          assert(not M.pendingLoadout)
          a.EditLoadoutButton.m_eventHandlers.button_action(nil,{})
          assert(M.pendingLoadout)
        """)

    def setup_tabs(self, private=False):
        if not private:
            self.run_lua("leave('back')")
        self.run_lua("""
          FocusType={Gamepad=10,MouseOver=11,MenuFlow=12}
          local v=M.pageView or M.root
          owner=v
          v.MainMenuTabs=v.MainMenuTabs or node('MainMenuTabs')
          tm=node('Tabs');v.MainMenuTabs.Tabs=tm
          tm._tabElements={};tm._currentTab=0
          function tabButton(i)
            local t=node('tab'..i)
            local m=node('MouseFocus'); t.child=m; t.MouseFocus=m
            m.m_eventHandlers.mouseenter=function() hovered=true end
            return t
          end
          calls={}
          LUI.TabManager.GetNumTabs=function(t) return #t._tabElements end
          LUI.TabManager.GetCurrentTabIndex=function(t) return t._currentTab end
          function LUI.TabManager.FocusTab(self,c,i,f)
            table.insert(calls,{c,i,f})
            self._currentTab=i
          end
          tm.FocusTab=LUI.TabManager.FocusTab
          tick()
          tm._tabElements={tabButton(0),tabButton(1),tabButton(2)}
          tick()
          b=tm._tabElements[2];area=b.MouseFocus
          function event(button,k,inside)
            return button.m_eventHandlers[k](button,{name=k,controller=0,inside=inside})
          end
        """)

    def test_tabs_attach_late_keep_native_hover_and_reject_replaced_elements(self):
        self.setup_tabs()
        self.run_lua("""
          assert(M.wiredCount==3 and M.tabButtons[2]==b)
          local bound=b.m_eventHandlers.button_action
          for i=1,12 do tick() end
          assert(b.m_eventHandlers.button_action==bound)
          event(area,'mouseenter');assert(hovered)
          assert(not event(area,'touchend',false));tick();assert(#calls==0)
          event(area,'touchend');event(area,'mouseup');event(b,'button_action');tick()
          assert(#calls==1 and M.tabIndex==1 and calls[1][2]==1)
          event(area,'leftmouseup');tick();assert(#calls==1)
          local old=tm._tabElements[1];event(old,'button_action')
          tm._tabElements[1]=tabButton(0);tick()
          assert(#calls==1 and not event(old,'button_action'))
          event(tm._tabElements[1],'button_action');tick();assert(#calls==2 and M.tabIndex==0)
          b.MouseFocus=node('MouseFocus');b.child=b.MouseFocus;tick()
          assert(not event(area,'mouseup'));event(b.child,'touchend');tick();assert(M.tabIndex==1)
        """)

    def test_tabs_forward_gamepad_and_mouse_origin_only_to_the_owning_page(self):
        for private in (False, True):
            with self.subTest(private=private):
                self.setUp()
                self.setup_tabs(private)
                self.run_lua("""
                  local classMethod=LUI.TabManager.FocusTab
                  assert(tm:FocusTab(2,1,FocusType.Gamepad) and #calls==0)
                  tick();assert(#calls==1 and calls[1][1]==2 and calls[1][2]==1 and calls[1][3]==10)
                  owner.__labPageLayer=node('overlay')
                  assert(not tm:FocusTab(0,2,FocusType.MouseOver));tick();assert(#calls==1)
                  owner.__labPageLayer=nil
                  tm:FocusTab(0,2,FocusType.MouseOver);tick()
                  assert(#calls==2 and calls[2][3]==11)
                  tm:FocusTab(0,0,FocusType.MenuFlow);assert(#calls==3 and calls[3][3]==12)
                  assert(LUI.TabManager.FocusTab==classMethod)
                  local old=tm;owner.MainMenuTabs.Tabs=node('replacement')
                  assert(not old:FocusTab(0,1,FocusType.Gamepad));tick();assert(#calls==3)
                """)

    def setup_home(self, broken=False, cold=False):
        self.run_lua("""
          _1080p=1
          CONDITIONS={IsPC=function() return false end}
          originalPC=CONDITIONS.IsPC
          LUI.primaryRoot={getRect=function() return 0,0,1440,1080 end}
          local function hintWidget()
            local e=node('hint')
            e.SetRGBFromInt=noop; e.SetFont=noop; e.SetFontSize=noop; e.SetAlignment=noop
            e.setText=function(s,v) s.text=v end
            e.SetVisible=function(s,v) s.visible=v end
            e.addElement=function(s,c) s.content=c end
            return e
          end
          LUI.UIImage={new=hintWidget}
          LUI.UIText={new=hintWidget}
          LUI.Alignment={Center=1}
          FONTS={GetFont=function(f) return f end,PrimaryBold={File='bold'}}
          lab=ProjectWZMLocalCustomization
          lab.brMaps={{ref='island',name='重生岛'}}
          ProjectWZMMPMaps={{ref='test',name='工地'}}
          ProjectWZMMPModes={{ref='war',name='团队死斗'}}
          imgReads=0
          Lab.mapImage=function(ref) imgReads=imgReads+1; return 'image_'..ref end
          RegisterMaterial=function(name) return name end
          template={playlistRef='privatematch',disabled=true,buttonData={header='stock',image='default'}}
          function populate(host,c)
            if host.id~='PlayMenu' then other=true;return end
            assert(c==0 and CONDITIONS.IsPC() and _1080p==0.75)
            if broken then error('row construction failed') end
            local d=host._modifiedMenuData
            assert(d.isGameMenu and #d==1 and #d[1].rowData==4 and d[1].isPredefinedRow)
            assert(host._scopedData.currentRowIndex==1)
            row={_rowData=d[1].rowData,_buttons={},_currentButtonIndex=1,
                 UpdateKeyart=function(_,data) keyart=data.playlistDesc end}
            host._rows={row}
            for i,item in ipairs(row._rowData) do
              local button=node(item.id)
              button.index=i
              button.m_eventHandlers.button_over=function() hover=i end
              button.getRect=function() return 20,940,420,1140 end
              button.GetAnchorsAndPosition=function() return {top=-100,bottom=0} end
              button.PlaylistMode={setText=function(_,v) sub=v end}
              button.Image={setImage=function(_,v) image=v end}
              row._buttons[i]=button
            end
          end
          PLAY_MENU={PopulateRows=populate,PrivateMatchButtonList={template}}
          function buildHome(root)
            PLAY_MENU.PopulateRows(node('OtherPage'),0)
            play=node('PlayMenu')
            root.MainMenuTabs.activeTabWidget=play
            oldData={{rowName='stock',rowData={template}},{rowName='online'}}
            play._modifiedMenuData=oldData
            play._scopedData={currentRowIndex=2,currentButtonIndex=8}
            play.CategoryList={GetAnchorsAndPosition=function() return {top=800,bottom=1600} end,
              SetTop=function(_,v) movedTop=v end,SetBottom=function(_,v) movedBottom=v end}
            PLAY_MENU.PopulateRows(play,0)
            assert(_1080p==1.18)
          end
          opened={}
          pageModule.openHomeLayer=function(owner,tab)
            assert(owner==M.root);table.insert(opened,tab);owner.__labPageLayer=node(tab);return true
          end
          function press(i,event)
            local b=row._buttons[i]
            return b.m_eventHandlers[event or 'button_action'](b,{controller=0,name=event or 'button_action'})
          end
        """)
        self.vm.globals().broken = broken
        if cold:
            self.run_lua("""
              local module=PLAY_MENU
              PLAY_MENU=nil
              M.prevLoad=function(name)
                if name=='playmenu' then
                  assert(CONDITIONS.IsPC())
                  PLAY_MENU=module
                end
              end
            """)
        if broken:
            self.run_lua("M.page=nil;M.pageView=nil;M.state='idle';tick()")
        else:
            self.run_lua("leave('back')")

    def test_native_home_row_uses_local_data_and_measured_bounds(self):
        self.setup_home()
        self.run_lua("""
          assert(other and PLAY_MENU.PopulateRows==populate and CONDITIONS.IsPC==originalPC and _1080p==1)
          assert(#oldData==2 and template.disabled and template.buttonData.header=='stock')
          assert(row._rowData[1].buttonData.subHeader=='工地  ·  团队死斗')
          assert(row._rowData[1].buttonData.image=='image_test')
          assert(row._rowData[2].buttonData.image=='image_mp_mgl_rust')
          for i,k in ipairs({'start','map','advanced','lan'}) do
            local d=row._rowData[i]
            assert(d.homeAction==k and not d.disabled and not d.buttonAction and d.buttonData.header~='')
          end
          assert(math.abs(movedTop-734.9)<0.001 and math.abs(movedBottom-movedTop-800)<0.001)
          for i=1,20 do tick() end
          assert(imgReads==4 and M.wiredPlayCount==4)
          press(2,'button_over'); assert(hover==2 and not M.pendingHome)
          press(2); press(2,'button_action_disable'); assert(#opened==0); tick()
          assert(#opened==1 and opened[1]=='map' and not press(1))
          lab.selectedMap='island'; lab.mpMode='br'; tick(); assert(imgReads==4)
          M.root.__labPageLayer=nil; tick()
          assert(sub=='重生岛  ·  大逃杀' and image=='image_island' and imgReads==5)
          row._currentButtonIndex=1;lab.brZombie=true;tick();assert(keyart=='重生岛  ·  僵尸重生')
          press(4);tick();assert(opened[2]=='lan' and starts==0)
        """)

    def test_cold_start_loads_the_pc_constructor_before_binding_the_home_row(self):
        self.setup_home(cold=True)
        self.run_lua("""
          assert(PLAY_MENU.PopulateRows==populate and CONDITIONS.IsPC==originalPC)
          assert(row._rowData[1].homeAction=='start' and M.wiredPlayCount==4)
          press(1);row._rowData[1]=row._rowData[2];tick()
          assert(not M.pendingHome and starts==0 and #opened==0)
        """)

    def test_covered_menu_drops_queued_tab_changes(self):
        for private in (False, True):
            with self.subTest(private=private):
                self.setUp()
                self.setup_tabs(private)
                self.run_lua("""
                  event(b,'button_action')
                  owner.__labPageLayer=node('overlay');tick()
                  owner.__labPageLayer=nil;tick()
                  assert(#calls==0 and not tm.__labTabRoute.pending)
                """)

    def test_native_home_build_error_restores_shared_state(self):
        self.setup_home(broken=True)
        self.run_lua("""
          assert(M.state=='failed' and M.lastErr:find('row construction failed'))
          assert(PLAY_MENU.PopulateRows==populate and CONDITIONS.IsPC==originalPC and _1080p==1)
        """)

    def test_home_advanced_opens_settings_on_the_existing_lobby(self):
        self.setup_home()
        self.run_lua("""
          local root=M.root
          pageModule.openSettingsLayer=function(owner)
            assert(owner==root and M.pendingPrivate==nil and #fm.menuInfoStack==0)
            owner.__labPageLayer=node('settings')
            return true
          end
          assert(row._rowData[3].buttonData.header=='高级选项')
          press(3);assert(not root.__labPageLayer);tick()
          assert(root.__labPageLayer.id=='settings' and M.root==root)
          assert(starts==0 and #opened==0 and not M.page)
        """)

    def test_native_home_cancels_stale_actions_and_launches_only_once(self):
        self.setup_home()
        self.run_lua("""
          press(1,'button_action_disable');tick();assert(starts==0 and not M.pendingHome)
          press(1);M.root.MainMenuTabs.activeTabWidget=node('Weapons');tick();assert(starts==0)
          M.root.MainMenuTabs.activeTabWidget=play
          press(1);top.opening=true;tick();top.opening=false;tick();assert(starts==0)
          local b=row._buttons[1];press(1);row._buttons[1]=nil;tick();assert(starts==0)
          row._buttons[1]=b
          press(1);press(1);assert(starts==0);tick();assert(starts==1)
          press(1);tick();assert(starts==1)
          ProjectWZMMatchStart.phase='idle'
          row._buttons[4]=b;b.index=4;row._buttons[1]=nil
          press(4);tick();assert(opened[1]=='lan' and starts==1)
        """)

    def test_native_home_unavailable_map_opens_selection_instead_of_starting(self):
        self.setup_home()
        self.run_lua("""
          lab.selectedMap='missing';tick();press(1);tick()
          assert(starts==0 and opened[1]=='map')
          assert(not play.__labHome.startHint)
        """)

    def test_home_start_hint_tracks_acceptance_cancel_and_loading(self):
        self.setup_home()
        self.run_lua("""
          local home=play.__labHome
          local state=ProjectWZMMatchStart
          local originalStart=ProjectWZMLanStart
          ProjectWZMLanStart=function() return true end
          press(1);tick();assert(starts==0 and not home.startHint)
          ProjectWZMLanStart=originalStart
          press(1);press(1);tick()
          local hint=home.startHint
          assert(starts==1 and hint.visible and hint.content.text=='正在准备对局…')
          state.phase='startPending';tick();assert(hint.visible)
          state.phase='idle';tick();assert(not hint.visible)
          press(1);tick();assert(starts==2 and home.startHint==hint and hint.visible)
          state.phase='loading';tick();assert(hint.visible)
          state.started=true;tick();assert(not hint.visible)
        """)

    def test_home_and_private_stack_share_a_live_root_only_if_still_attached(self):
        self.setup_home()
        self.run_lua("""
          local old=M.root
          old.SetVisible=function(_,on) shown=on end
          old.processEvent=function(_,ev) assert(ev.name=='restore_focus');restored=true end
          main.child=node('other');main.child.next=old
          local function openPrivate()
            local _,ctors=debug.getupvalue(MenuBuilder.BuildRegisteredType,1)
            ctors.privatematchlobby=noop
            FenceGroups={}
            LUI.FlowManager.RequestAddMenu=function(name)
              assert(name=='PrivateMatchLobby');fm.menuInfoStack={{name=name,menu=node('private')}}
            end
            assert(M.openPrivateLobby())
            assert(M.page=='PrivateMatchLobby' and M.pageView and starts==0)
          end
          openPrivate();assert(shown==false)
          leave('back');assert(M.root==old and shown and restored and imgReads==4)
          openPrivate();main.child=nil
          old.getParent=function() error('stale root') end
          old.SetVisible=function() error('stale root') end
          leave('back');assert(M.root~=old and imgReads==8)
        """)

    def test_header_back_and_advanced_use_current_desktop_root(self):
        self.setup_tabs()
        self.run_lua("""
          local title=node('title');owner.MainMenuTabs.MenuTitle=title
          local arrow=node('back');title.BackButtonArrow=arrow
          local prompt=node('PanelPrompt');title.GlobalPlayerInfo={PanelPrompt=prompt}
          local opens=0
          pageModule.openSettingsLayer=function(v) assert(v==owner);opens=opens+1 end
          for i=1,3 do tick() end
          event(b,'button_action');tick();assert(M.tabIndex==1)
          event(prompt,'button_action');tick();assert(opens==1 and M.tabIndex==1)
          event(arrow,'button_action');tick();assert(M.tabIndex==0 and M.root==owner)
          owner.__labPageLayer=node('layer');assert(not event(prompt,'button_action'))
          tick();assert(opens==1)
        """)

    def test_loadout_header_events_are_scoped_to_the_active_view(self):
        self.open_loadout()
        self.run_lua("""
          local prompt=node('PanelPrompt')
          v.MenuTitle.GlobalPlayerInfo={PanelPrompt=prompt}
          M.loadoutView=nil;tick()
          local opens=0
          ProjectWZMLabOpenCfg=function() opens=opens+1;return true end
          assert(prompt.m_eventHandlers.button_action(prompt,{name='button_action'}));tick()
          assert(opens==1)
          M.loadoutView=node('other')
          assert(not prompt.m_eventHandlers.button_action(prompt,{name='button_action'}))
          assert(not M.pendingSystem)
        """)

    def open_loadout(self):
        self.run_lua("""
          leave('back')
          CONDITIONS={IsPC=function() return false end}
          function glEnabled() return true end
          CONDITIONS.IsGLGunsmithEnabled=glEnabled
          ATTACHMENT={GetAttachmentCategoryButton=function(category) assert(category=='receiver') end}
          LUI.IsLastInputKeyboardMouse=function() return keyboard==true end
          originalInput=LUI.IsLastInputKeyboardMouse
          GL_HACK={GetGunsmithMaxCategories=function() return 11 end}
          gunCameraCalls=0
          function nativeGunFocus(group,controller,category)
            gunCameraCalls=gunCameraCalls+1
            return controller,category
          end
          GUNSMITH={maxCategories=12,FocusGunPart=nativeGunFocus}
          LUI.FlowManager.GetCurrentMenu=function(w) return w.menu end
          local _,ctors=debug.getupvalue(MenuBuilder.BuildRegisteredType,1)
          ctors.loadoutoverview=noop
          v=node('LoadoutOverview')
          v.MenuTitle=node('MenuTitle')
          v.MenuTitle.SetupBackButton=function(s) s.back=(s.back or 0)+1 end
          v.MenuTitle.SetTitle=function(s,title) s.title=title end
          LUI.primaryRoot={getRect=function() return 0,0,1856,832 end}
          local pos={top=0,bottom=63}
          v.MenuTitle.GetAnchorsAndPosition=function() return pos end
          v.MenuTitle.getRect=function() return 55,-75+pos.top*1.15,1801,-75+pos.bottom*1.15 end
          v.MenuTitle.SetTop=function(_,top) pos.top=top end
          v.MenuTitle.SetBottom=function(_,bottom) pos.bottom=bottom end
          b=node('GunsmithButtonPrimary')
          taps=0
          b.processEvent=function(_,e) assert(e.name=='button_action'); taps=taps+1 end
          b.IsVisible=function() return true end
          b.GetAlpha=function() return alpha or 1 end
          b.getRect=function() return 10,20,80,50 end
          strip={PrimaryWeapon={GunsmithButton=b},SecondaryWeapon={}}
          strip.SetMouseHandling=function(self,enabled) self.mouse=enabled; self.mouseChanges=(self.mouseChanges or 0)+1 end
          strip._currFocus=strip.PrimaryWeapon
          v.LoadoutSelectButtons=strip
          sc={selectedLoadoutIndex=3,menuState=2}
          mainScope={}
          nativeMainScope=nil
          function getMainScope() return nativeMainScope end
          LUI.FlowManager.GetMainScopedData=getMainScope
          LUI.FlowManager.GetScopedData=function(w) return w==M.menu and mainScope or sc end
          LOADOUT.MENU_STATE={loadoutSelect=1,loadoutEdit=2}
          LOADOUT.GetFrontendLoadoutWithShowcase=function(c,i)
            assert(i==3); return {weaponSetups={[0]='rifle',[1]='pistol'}}
          end
          WEAPON={PrimarySlot=0,SecondarySlot=1,GenerateWeaponTable=function(w) return {weapon=w} end,
                  IsWeaponNoneValue=function() return false end,SetGunsmithSceneForWeapon=noop}
          local chunk=(loadstring or load)(string.rep(string.char(10),405)..[[
            local function scene(owner) scenes[#scenes+1]=owner end
            local a,b=noop,noop
            local function post(owner) a(); b(); scene(owner) end
            return function(owner) post(owner) end
          ]], '@ui/generated/menus/wzm/loadouts/mobilegunsmith.lua')
          ctors.mobilegunsmith=chunk()
          scenes={}
          LUI.UIImage={new=function()
            local image=node('image')
            image.SetRGBFromInt=noop
            image.SetHandleMouse=function(self,value) self.mouse=value end
            image.SetHandleTouchInput=function(self,value) self.touch=value end
            image.setPriority=function(self,value) self.priority=value end
            return image
          end}
          WEAPON.SetGunsmithSceneForWeapon=function(w) scenes[#scenes+1]=w end
          FrontEndScene={HideAllCharacters=noop}
          LOOT={itemTypes={WEAPON=1}}
          models={}
          function setup(_,c,p) models[#models+1]=p.weaponTable.weapon end
          MobileItemPreview={BuildViewer=function(owner,c,p)
            owner.ProductViewArea=node('MobileWeaponViewer')
            owner.ProductViewArea.Setup=setup
            setup(owner,c,p)
          end}
          M.loadoutButton=node('EditLoadoutButton')
          M.loadoutHandler=function()
            groupAtOpen=LOADOUT.GetLoadoutStatsGroup()
            top={name=v.id,menu=v}
            fm.menuInfoStack={top}
          end
          M.pendingLoadout=true
          tick(); tick()
          assert(M.loadoutOpen and v.MenuTitle.back==1)
          assert(LUI.FlowManager.GetMainScopedData()==mainScope)
          nativeMainScope={}
          assert(LUI.FlowManager.GetMainScopedData()==nativeMainScope)
          nativeMainScope=nil
          assert(strip.mouse==true and strip.mouseChanges==1)
        """)

    def test_rebuilt_menu_returns_to_weapons_once_without_leaking_loadout_scope(self):
        self.open_loadout()
        self.run_lua("""
          M.tabIndex=1
          local calls=0
          LUI.TabManager.FocusTab=function(tm,_,idx)
            assert(idx==1); calls=calls+1; tm.index=idx
          end
          local fresh=node('MainMenuMobile')
          top={name=fresh.id,menu=fresh,onTop=true}; fm.menuInfoStack={top}
          tick()
          assert(M.state=='idle' and not M.loadoutOpen and not CONDITIONS.IsPC())
          assert(LOADOUT.GetLoadoutStatsGroup==stockLoadoutGroup)
          tick(); tick()
          assert(M.menu==fresh and M.tabIndex==1 and calls==1)
          assert(M.root.MainMenuTabs.Tabs.scales==nil)
          top={name=main.id,menu=main,onTop=true}; fm.menuInfoStack={top}
          tick(); tick()
          assert(M.menu==main and M.tabIndex==0 and calls==1)
        """)

    def test_preview_changes_only_on_selection_and_restores_scope_on_rebuild(self):
        self.open_loadout()
        self.run_lua("""
          tick(); tick(); assert(#models==1 and models[1]=='rifle')
          strip._currFocus=strip.SecondaryWeapon
          tick(); tick(); assert(#models==2 and models[2]=='pistol')
          local g=node('GunsmithTabsMenu')
          g.activeTabWidget=node('Gunsmith')
          local stats=node('StatsWithDetails')
          local function capture(parent)
            parent.addElement=function(self,img)
              assert(not self.backer and img.id=='LabGunsmithBacker' and img.priority<0)
              assert(img.mouse==false and img.touch==false)
              self.backer=img
            end
          end
          local button=node('DetailButton')
          button.Background={GetAnchorsAndPosition=function()
            return {leftAnchor=0,rightAnchor=1,topAnchor=0,bottomAnchor=1,left=34,right=116,top=13,bottom=38}
          end}
          local progress=node('ProgressionButton')
          capture(stats); capture(button); capture(progress)
          g.activeTabWidget.GunsmithWeaponDetails={StatsWithDetails=stats,ProgressionButton=progress}
          g.activeTabWidget.GLGunsmithButton1={GunsmithButton={DetailButton=button}}
          g.activeTabWidget._weaponTable={weapon='modified'}
          top={name=g.id,menu=g}; tick(); tick()
          assert(#models==3 and models[3]=='modified' and stats.backer and button.backer and progress.backer)
          assert(#scenes==3 and scenes[1]=='rifle' and scenes[2]=='pistol' and scenes[3]==g.activeTabWidget)
          g.activeTabWidget._weaponTable={weapon='updated'}
          tick(); tick()
          assert(#models==4 and models[4]=='updated' and stats.scales==1 and #scenes==3)
          top={name='AttachmentSelect',menu=node('AttachmentSelect')}; tick()
          top={name=g.id,menu=g}; tick(); assert(#scenes==4 and scenes[4]==g.activeTabWidget)
          top={name=v.id,menu=v}; tick(); assert(v.MenuTitle.back==1 and scenes[5]=='pistol')
          fm.menuInfoStack={}
          top={name=main.id,menu=node(main.id)}; tick()
          assert(not M.loadoutOpen and not M.gunsmithScene and not CONDITIONS.IsPC() and CONDITIONS.IsUsingMobileLayout==nil)
          assert(GUNSMITH.maxCategories==12 and GL_HACK.GetGunsmithMaxCategories()==11)
          assert(LUI.FlowManager.GetMainScopedData==getMainScope)
        """)

    def test_desktop_focus_restore_does_not_send_a_vise_camera_for_mobile_preview(self):
        self.open_loadout()
        self.run_lua("""
          local source='@ui/generated/widgets/frontend/mp/cas/gunsmith/gunsmithbuttongroupbase.lua'
          local text=[[return function(group,controller,category)
            group.focusRestored=true
            local a,b=GUNSMITH.FocusGunPart(group,controller,category)
            return a,b
          end]]
          local compile=loadstring or load
          local function callback(path,line)
            return assert(compile(string.rep(string.char(10),line-1)..text,path))()
          end
          local gun=node('GunsmithTabsMenu')
          local detail={menu=gun}
          local group={GunsmithButton={DetailButton=detail}}
          local restore=callback(source,326)
          assert(restore(group,0,'magazine')==nil)
          assert(group.focusRestored and gunCameraCalls==0)
          assert(callback(source,327)(group,0,'magazine')==0)
          assert(callback('@another.lua',326)(group,0,'magazine')==0)
          detail.menu=node('MobileGunsmithTabsMenu')
          local c,part=restore(group,1,'optic')
          assert(c==1 and part=='optic' and gunCameraCalls==3)
          fm.menuInfoStack={}
          top={name=main.id,menu=main,onTop=true}; tick()
          assert(GUNSMITH.FocusGunPart==nativeGunFocus)
          detail.menu=gun
          assert(restore(group,0,'magazine')==0 and gunCameraCalls==4)
        """)

    def test_loadout_titles_move_once_and_keep_their_width(self):
        self.open_loadout()
        self.run_lua("""
          local function measured(id)
            local n=node(id)
            n.GetAnchorsAndPosition=function() return {left=70,right=430,top=10,bottom=40} end
            for _,key in ipairs({'Left','Right','Top','Bottom'}) do
              n['Set'..key]=function(self,pos) assert(not self[key]); self[key]=pos end
            end
            return n
          end
          M.loadoutView=nil; v.MenuTitle=node('header')
          v.MenuTitle.SetupBackButton=noop
          v.MenuTitle.MenuTitle=measured('title')
          v.MenuTitle.getRect=function() return 0,0,1800,72 end
          v.LoadoutDetailPanel=measured('LoadoutDetailPanel')
          tick(); tick()
          local title=v.MenuTitle.MenuTitle
          assert(math.abs(title.Left-131.2)<0.01 and title.Right-title.Left==360)
          assert(title.scales==1 and v.LoadoutDetailPanel.Top>10)
          assert(v.LoadoutDetailPanel.Bottom-v.LoadoutDetailPanel.Top==30)
          local g=node('GunsmithTabsMenu')
          g.activeTabWidget=node('Gunsmith')
          local name=measured('WeaponName')
          g.activeTabWidget.GunsmithWeaponDetails={WeaponName=name}
          top={name=g.id,menu=g}; tick(); tick()
          assert(name.Top>10 and name.Bottom-name.Top==30)
        """)

    def test_magazine_slot_stays_above_the_footer(self):
        self.open_loadout()
        self.run_lua("""
          ATTACHMENT.GetAttachmentCategoryButton=function(name) assert(name=='magazine'); return 8 end
          local view=node('GunsmithTabsMenu')
          local gun=node('Gunsmith')
          view.activeTabWidget=gun
          local slot=node('GLGunsmithButton8')
          gun.GLGunsmithButton8=slot
          gun.HelperBar={getRect=function() return 0,755,1800,832 end}
          slot.GunsmithButton={getRect=function() return 948,801,1064,895 end}
          slot.getRect=function() return 948,761,1159,859 end
          slot.GetAnchorsAndPosition=function() return {top=658,bottom=743} end
          slot.SetTop=function(self,y) assert(not self.top); self.top=y end
          slot.SetBottom=function(self,y) assert(not self.bottom); self.bottom=y end
          top={name=view.id,menu=view}; tick(); tick()
          assert(math.abs((658-slot.top)*98/85-152)<0.01)
          assert(math.abs(slot.bottom-slot.top-85)<0.01)
        """)

    def test_gunsmith_touch_requires_visible_focused_button_and_same_finger(self):
        self.open_loadout()
        self.run_lua("""
          local h=v.m_eventHandlers
          local e={id=1,x=20,y=30}
          alpha=0; h.touchbegin(v,e); h.touchend(v,e); assert(taps==0)
          alpha=1; h.touchbegin(v,e); h.touchcancel(v,e); h.touchend(v,e); assert(taps==0)
          alpha=1; h.touchbegin(v,e); h.touchend(v,{id=1,x=100,y=30}); assert(taps==0)
          h.touchbegin(v,e); h.touchend(v,{id=2,x=20,y=30}); assert(taps==0)
          h.touchend(v,e); h.touchend(v,e); assert(taps==1)
          h.touchbegin(v,e); strip._currFocus=strip.SecondaryWeapon; h.touchend(v,e)
          assert(taps==1)
        """)

    def test_gunsmith_touch_uses_the_secondary_widget_even_with_a_duplicate_id(self):
        self.open_loadout()
        self.run_lua("""
          local secondary=strip.SecondaryWeapon
          local weapon,gun=node('WeaponButton'),node(b.id)
          secondary.WeaponButton,secondary.GunsmithButton=weapon,gun
          weapon.processEvent=function(_,e)
            assert(e.name=='button_over')
            strip._currFocus=secondary
          end
          gun.IsVisible=function() return true end
          gun.GetAlpha=function() return 1 end
          gun.getRect=function() return 90,20,150,50 end
          local opened=0
          gun.processEvent=function(_,e)
            assert(e.name=='button_action' and strip._currFocus==secondary)
            opened=opened+1
          end
          tick()
          local e={id=2,x=110,y=30}
          v.m_eventHandlers.touchbegin(v,e)
          v.m_eventHandlers.touchend(v,e)
          assert(taps==0 and opened==1)
        """)

    def test_gunsmith_touch_rebinds_after_weapon_card_refresh(self):
        self.open_loadout()
        self.run_lua("""
          local item=strip.PrimaryWeapon
          local e={id=2,x=20,y=30}
          assert(b.m_eventHandlers.touchbegin(b,e))
          local replacement=node(b.id)
          local highlight=node('Button')
          highlight.SetHandleTouchInput=function(self,on) assert(not on and not self.bound); self.bound=true end
          replacement.IsVisible=b.IsVisible; replacement.GetAlpha=b.GetAlpha
          replacement.getRect=b.getRect; replacement.processEvent=b.processEvent
          item.GunsmithButton=replacement
          item.WeaponButton={Button=highlight}
          tick(); tick()
          assert(highlight.bound and strip.mouseChanges==1)
          local h=replacement.m_eventHandlers
          local begin=h.touchbegin
          h.touchend(replacement,e); assert(taps==0)
          assert(h.touchbegin(replacement,e))
          assert(h.touchend(replacement,e) and taps==1)
          tick(); assert(replacement.m_eventHandlers.touchbegin==begin)
          h.touchbegin(replacement,e)
          sc.menuState=1; tick()
          sc.menuState=2; tick()
          h.touchend(replacement,e); assert(taps==1)
        """)

    def test_gunsmith_press_is_shared_across_pointer_surfaces_and_mouse_tracks_edit(self):
        self.open_loadout()
        self.run_lua("""
          local e={id=1,x=20,y=30}
          local h=v.m_eventHandlers
          b.m_eventHandlers.touchbegin(b,e)
          h.touchbegin(v,e)
          h.touchend(v,e)
          b.m_eventHandlers.touchend(b,e)
          assert(taps==1)
          tick(); tick(); assert(strip.mouseChanges==1)
          sc.menuState=1; tick(); tick()
          assert(strip.mouse==false and strip.mouseChanges==2)
          h.touchbegin(v,e); h.touchend(v,e); assert(taps==1)
          sc.menuState=2; tick()
          h.touchbegin(v,e); h.touchend(v,e); assert(taps==2)
        """)

    def test_loadout_names_follow_the_engine_order(self):
        self.open_loadout()
        self.run_lua("""
          local grid=node('Loadouts')
          v.Loadouts=grid
          local first,second=node('LoadoutButton0'),node('LoadoutButton1')
          grid.child=first; first.next=second
          grid.GetChildPosition=function(_,card) return card==first and 0 or 1,0 end
          grid.GetContentIndex=function(_,x,y) return x end
          local writes=0
          for _,b in ipairs({first,second}) do
            b._typeName='LoadoutButton'
            b._loadoutName=''
            b.SetHeaderText=function(self,name) self.text=name; writes=writes+1 end
          end
          local rows={[0]={loadoutIndex=3,loadout='Favorite'},[1]={loadoutIndex=0,loadout='Custom'}}
          LOADOUT.GetValidLoadouts=function() return rows,2 end
          LOADOUT.MobileGetCustomLoadoutName=function(row,index) return row..index end
          for i=1,10 do tick() end
          assert(first.text=='Favorite1' and second.text=='Custom2')
          assert(writes==2)
          rows[0],rows[1]=rows[1],rows[0]
          for i=1,5 do tick() end
          assert(first.text=='Custom1' and second.text=='Favorite2')
          assert(writes==4)
        """)

    def test_loadout_selection_follows_virtual_grid_and_native_profile(self):
        self.open_loadout()
        self.run_lua("""
          local favorite={name='Favorite',weaponSetups={[0]='rifle',[1]='pistol'}}
          local custom={name='Custom',weaponSetups={[0]='smg',[1]='launcher'}}
          local rows={[0]={loadoutIndex=3,loadout=favorite},[1]={loadoutIndex=0,loadout=custom}}
          local grid=node('Loadouts')
          local card=node('LoadoutButton0')
          card._typeName='LoadoutButton'
          card.x=1
          grid.GetChildPosition=function(_,child) return child.x,0 end
          grid.GetContentIndex=function(_,x,y) assert(y==0); return x end
          grid.child=card; v.Loadouts=grid
          LOADOUT.GetValidLoadouts=function(c)
            assert(c==0 and LOADOUT.GetLoadoutStatsGroup()==CoD.StatsGroup.RankedLoadouts)
            return rows,2
          end
          LOADOUT.MobileGetCustomLoadoutName=function(row) return row.name end
          LOADOUT.GetFrontendLoadoutWithShowcase=function(c,i,showcase)
            assert(c==0 and showcase==false)
            assert(LOADOUT.GetLoadoutStatsGroup()==CoD.StatsGroup.RankedLoadouts)
            return i==0 and custom or favorite
          end
          local calls,edits=0,0
          local focus=noop
          local reject=true
          card.SetHeaderText=function(self,name) self.text=name end
          card.m_eventHandlers.button_over=focus
          card.m_eventHandlers.button_action=function(self,e)
            assert(e.controller==0 and sc.menuState==1)
            assert(self.index==rows[self.x].loadoutIndex and self.playerData==rows[self.x].loadout)
            assert(self.isDefault==false)
            if reject then return false end
            calls=calls+1
            -- The desktop transition has its own default selection and strip contents.
            sc.selectedLoadoutIndex=3; sc.loadoutIndex=3; sc.menuState=2
            self._loadoutName='Default'
            strip.editData=favorite
            return true
          end
          strip.SetupGridItems=function(self,c,index,row,default,owner)
            assert(c==0 and owner==v and default==nil)
            assert(index==sc.loadoutIndex and index==sc.selectedLoadoutIndex)
            assert(row==rows[card.x].loadout)
            self.editData=row
            self.editIndex=index
            edits=edits+1
          end
          sc.menuState=1
          for i=1,5 do tick() end
          assert(card.text=='Custom' and card.m_eventHandlers.button_over==focus)
          local activate=card.m_eventHandlers.button_action
          assert(activate(card,{controller=0,mouse=true})==false)
          assert(calls==0 and edits==0 and sc.menuState==1 and sc.selectedLoadoutIndex==3)
          reject=false
          assert(activate(card,{controller=0,mouse=true}))
          tick()
          assert(calls==1 and edits==1 and strip.editIndex==0 and strip.editData==custom and models[#models]=='smg')
          assert(v.MenuTitle.title=='Custom')
          strip._currFocus=strip.SecondaryWeapon
          tick(); assert(models[#models]=='launcher')
          local gunIndex
          b.processEvent=function(_,e)
            assert(e.name=='button_action' and sc.loadoutIndex==sc.selectedLoadoutIndex)
            assert(LOADOUT.GetLoadoutStatsGroup()==CoD.StatsGroup.RankedLoadouts)
            gunIndex=sc.selectedLoadoutIndex
          end
          strip._currFocus=strip.PrimaryWeapon
          local touch={id=1,x=20,y=30}
          v.m_eventHandlers.touchbegin(v,touch)
          v.m_eventHandlers.touchend(v,touch)
          assert(gunIndex==0)

          sc.menuState=1; card.x=0
          -- The same widget can represent a new row before the next pump tick.
          assert(card.m_eventHandlers.button_action==activate and activate(card,{controller=0}))
          tick()
          assert(card.text=='Favorite')
          assert(calls==2 and edits==2 and strip.editIndex==3 and strip.editData==favorite and models[#models]=='rifle')
          assert(v.MenuTitle.title=='Favorite')
        """)

    def test_loadout_header_is_shifted_in_local_units(self):
        self.open_loadout()
        self.run_lua("""
          local title=v.MenuTitle
          local _,y,_,bottom=title:getRect()
          assert(math.abs(y)<0.01 and math.abs(bottom-63*1.15)<0.01)
          local pos=title:GetAnchorsAndPosition()
          local offset=pos.top
          tick(); tick()
          assert(pos.top==offset and title.back==1)
        """)

    def test_platform_scope_tracks_stack_even_with_an_intervening_page(self):
        self.open_loadout()
        self.run_lua("""
          top={name='Settings',menu=node('Settings')}
          tick(); assert(M.loadoutOpen and CONDITIONS.IsPC())
          fm.menuInfoStack={top}
          tick(); assert(not M.loadoutOpen and not CONDITIONS.IsPC())
        """)

    def test_multiplayer_loadout_group_tracks_the_whole_stack(self):
        self.open_loadout()
        self.run_lua("""
          local mp=CoD.StatsGroup.RankedLoadouts
          assert(groupAtOpen==mp and LOADOUT.GetLoadoutStatsGroup()==mp)
          local gun={name='GunsmithTabsMenu',menu=node('GunsmithTabsMenu')}
          local attachment={name='AttachmentSelect',menu=node('AttachmentSelect')}
          local settings={name='Settings',menu=node('Settings')}
          local overview=top
          for _,page in ipairs({gun,attachment,settings,gun,overview}) do
            fm.menuInfoStack={overview,page}
            top=page; tick(); assert(LOADOUT.GetLoadoutStatsGroup()==mp)
          end
          fm.menuInfoStack={}; top={name=main.id,menu=main,onTop=true}
          tick()
          assert(LOADOUT.GetLoadoutStatsGroup==stockLoadoutGroup)
          assert(LOADOUT.GetLoadoutStatsGroup()==CoD.StatsGroup.WZRankedLoadouts)
          M.loadoutHandler=function() error('failed to open') end
          M.pendingLoadout=true; tick()
          assert(LOADOUT.GetLoadoutStatsGroup==stockLoadoutGroup and not M.loadoutOpen)
        """)

    def test_gunsmith_receiver_guard_matches_only_native_category_setup(self):
        self.open_loadout()
        self.run_lua("""
          assert(LUI.IsLastInputKeyboardMouse==originalInput and not originalInput())
          keyboard=true; assert(LUI.IsLastInputKeyboardMouse())
          assert(CONDITIONS.IsGLGunsmithEnabled~=glEnabled and CONDITIONS.IsGLGunsmithEnabled())
          local source='@ui/generated/menus/frontend/mp/cas/loadouts/gunsmith/gunsmithbase.lua'
          local code='return function() local enabled=CONDITIONS.IsGLGunsmithEnabled(); return enabled end'
          local function compileAt(line,name) return assert(load(string.rep(string.char(10),line-1)..code,name))() end
          assert(not compileAt(1009,source)())
          assert(compileAt(1010,source)() and compileAt(1009,'@other.lua')())
          top={name='GunsmithTabsMenu',menu=node('GunsmithTabsMenu')}
          fm.menuInfoStack={top}; tick()
          assert(LUI.IsLastInputKeyboardMouse==originalInput)
          fm.menuInfoStack={}; top={name=main.id,menu=main,onTop=true}; tick()
          assert(CONDITIONS.IsGLGunsmithEnabled==glEnabled)
        """)

    def test_missing_category_fields_are_absent_again_after_close(self):
        self.run_lua("""
          leave('back')
          CONDITIONS={}; GL_HACK={}; GUNSMITH={}
          local _,ctors=debug.getupvalue(MenuBuilder.BuildRegisteredType,1)
          ctors.loadoutoverview=noop
          M.loadoutButton=node('EditLoadoutButton')
          M.loadoutHandler=function()
            top={name='LoadoutOverview',menu=node('LoadoutOverview')}
            fm.menuInfoStack={top}
          end
          M.pendingLoadout=true; tick()
          assert(GUNSMITH.maxCategories==11 and GL_HACK.GetGunsmithMaxCategories()==10)
          fm.menuInfoStack={}; top={name=main.id,menu=main,onTop=true}
          tick()
          assert(GL_HACK.GetGunsmithMaxCategories==nil and GUNSMITH.maxCategories==nil)
        """)
