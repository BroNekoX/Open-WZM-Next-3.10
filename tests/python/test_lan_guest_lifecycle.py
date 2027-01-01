"""Run the actual LAN role and start gates across a UI VM roster gap."""
from pathlib import Path
import unittest

try:
    from lupa import LuaRuntime
except ImportError:
    LuaRuntime = None


LUA = Path(__file__).resolve().parents[2] / 'src/lua'


def fragment(file, start, end):
    s = (LUA / file).read_text(encoding='utf8')
    a = s.index(start)
    return s[a:s.index(end, a)]


@unittest.skipUnless(LuaRuntime, 'requires lupa')
class LanGuestLifecycle(unittest.TestCase):
    def test_roster_gap_and_guest_confirmation_between_frames(self):
        vm = LuaRuntime(unpack_returned_tuples=True)
        gate = fragment('boot_gate.lua', 'local function lanJoinPending()', 'local function lanRoomShow(')
        start = fragment('boot_match.lua', 'state.cancel=function()', ' -- 停房后的 1 秒恢复')
        create = fragment('boot_match.lua', '  if state.phase=="create" then', '   -- BR 主机同样')
        vm.execute("""
            reads=0; size=1; seat=nil
            state={phase='idle'}; Lab={log=function() end}
            ProjectWZMLanState={lanGuest=1,lanRevision=2}
            local function lanRoomRosterNow() reads=reads+1;return size,seat end
            local hint=setmetatable({}, {__index=function()return function()end end})
            FONTS={PrimaryBold={},GetFont=function()end};_1080p=1
            LUI={UIText={new=function()return hint end},Alignment={}}
            menu={addElement=function()end,Wait=function()return {}end}
        """ + gate + start + """
            return 'allowed'
            end
            click=start
            function advance()
        """ + create + """
            return lanHost,lanMembers
            end end
        """)
        g = vm.globals()
        self.assertIs(g.click(g.menu), True)
        self.assertEqual(g.reads, 1)
        g.ProjectWZMLanState.lanGuest = 0
        self.assertEqual(g.click(g.menu), 'allowed')
        g.state.phase = 'create'
        g.ProjectWZMLanState.lanGuest = 1
        self.assertEqual(g.advance(), 'local-play:reset-idle')
        self.assertEqual(g.state.phase, 'idle')
        self.assertEqual(g.state.gen, 1)
        g.state.phase, g.size, g.seat = 'create', 2, True
        self.assertEqual(g.advance(), (True, 2))
        self.assertEqual(g.reads, 4)
        g.state.phase, g.size, g.seat = 'idle', 1, None
        g.ProjectWZMLanState.lanGuest = 0
        g.ProjectWZMLanState.joinBusy = True
        self.assertIs(g.click(g.menu), True)
        g.ProjectWZMLanState.joinBusy = False
        vm.execute('ProjectWZMLocalCustomization={lanRoomJoinAt=os.time(),lanJoinSeq=4}')
        self.assertIs(g.click(g.menu), True)
        g.ProjectWZMLanState.joinAck = 4
        self.assertEqual(g.click(g.menu), 'allowed')

    def test_rejected_click_does_not_initialize_system_link(self):
        vm = LuaRuntime()
        send = fragment('lab_page.lua', '  local function lanState()', '    -- 点了加入就回 MainMenu')
        vm.execute("""
            local lab={}; calls=0
            ProjectWZMLanState={lanGuest=1,partyActive=0}
            ProjectWZMSystemLinkReady=function() calls=calls+1 end
        """ + send + """
            end
            send=sendLan
        """)
        g = vm.globals()
        g.send('join', '0')
        self.assertEqual(g.calls, 0)
        self.assertIsNone(g.ProjectWZMLanCmd)
        g.ProjectWZMLanState.lanGuest = 0
        g.send('joinip', '192.168.1.2')
        g.send('join', '0')
        self.assertEqual(g.calls, 1)
        self.assertEqual(g.ProjectWZMLanCmd, '1|joinip|192.168.1.2')

    def test_cancel_then_native_confirmation_exits_once(self):
        vm = LuaRuntime()
        exit_code = fragment('part_lanroom.lua', '  leaveRoom = function()', "  startBtn = roomButton('lanroom_start'")
        confirm = fragment('part_lanroom.lua', '    local joining = roleName', '    local hostName = nil')
        vm.execute("""
            lab={lanCmdSeq=8,lanRoomJoinAt=os.time()};role='joining'
            menu={};st={joinBusy=true,joinAck=8}; waitLbl={setText=function()end}
            local function setVisible()end
        """ + exit_code + """
            function show(roleName)
        """ + confirm + ' end')
        g = vm.globals()
        g.leaveRoom()
        g.leaveRoom()
        self.assertEqual(g.ProjectWZMLanCmd, '9|cancel|')
        self.assertIsNone(g.ProjectWZMLanRestartPartyAt)
        g.st.lanGuest, g.st.partyActive, g.st.partyHost = 1, 1, 0
        g.st.joinAck, g.st.joinBusy = 9, False
        g.show('guest')
        self.assertIsNone(g.lab.lanAdminCmd)
        g.menu['__labRoomRefresh'] = True
        g.show('guest')
        g.show('guest')
        self.assertEqual(g.lab.lanAdminCmd, '10|lobby_leave|')
        self.assertIsNotNone(g.ProjectWZMLanRestartPartyAt)
