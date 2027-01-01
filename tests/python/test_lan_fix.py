# -*- coding: utf-8 -*-
"""局域网修复块（lablanfix）的源码契约测试。

老外 build 202612150935 的 LAN party fixes（js:2943-3032）：
  0x145d304 完整版加入检查 -> 0；0x119bec8 成员移除越界保护；0x1246ecc 空闲链表头补空环。
v6.6.1 P0（2026-12-17，otherwzm 202612170057 js:2843-2942）：
  0x200177c join wait 替换；0x1248954/0x1248a84/0x1248a8c party-state reader 三补丁；
  0x1e82754/0x1e93848 LUI model subscription/update 错误两补丁。
0x5da2db8 / 0xbacf760 是本包真实存在的数据偏移（g_party / gueststats override，见
reverse/findings/lan-660-20261217.md §3），不是“不存在的库”；本轮 P0 不使用它们。
"""
import json
import os
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
JS = os.path.join(ROOT, 'src', 'js', 'lan_fix.js')
ABI = os.path.join(ROOT, 'abi', '3.10-cn.json')
CLEAN = os.path.join(ROOT, 'tools', 'clean_base.py')


def read(p):
    with open(p, encoding='utf-8') as f:
        return f.read()


class LanFixSourceTest(unittest.TestCase):
    def test_block_is_wired_at_boot(self):
        cb = read(CLEAN)
        self.assertIn("splice_js_block(js, 'lablanfix', JS_ANCHOR_BOOT, JS_LANFIX)", cb)
        self.assertIn("allowed.add('lablanfix')", cb)

    def test_offsets_and_guards(self):
        src = read(JS)
        for token in (
            '0x145d304', '0xa9be7bfd', 'fullgame',
            '0x119bec8', '0xa9bd7bfd', '0x1f5d8', '0x1f5d0', '0x185', 'slot>=200',
            '0x1246ecc', '0xd10283ff',
            'NativeCallback', 'Interceptor.replace', 'Interceptor.attach',
            'labLanRemoveOrig(party,slot)',
        ):
            self.assertIn(token, src, token)

    def test_p0_offsets_and_byte_guards(self):
        src = read(JS)
        for token in (
            '0x200177c', '0xa9bd7bfd', '0x20017f8', '0x17f7a88', '0x11bfdc0',
            '0x565bf40', '0xba6f57c', '0x5f7e4f0',
            '0x1248954', '0x1248a84', '0x1248a8c',
            '0x1e82754', '0x1e93848', '0x47d9c7c',
            'Arm64Writer', 'Memory.patchCode', 'wzm-lan',
            'join wait', 'partystate', 'subscription',
            'labLanJoinOrig(lc)', "putMovRegReg('x0','x19')", '0x12800021',
        ):
            self.assertIn(token, src, token)
        # 老字节与原字节都必须在源码里：不匹配只 log + 跳过，不能无条件 patchCode。
        for token in ('0xba,0x0f,0x0c,0x94', '0x6e,0x0f,0x0c,0x94',
                      '0x6c,0x0f,0x0c,0x94', '0xa0,0x01,0x00,0x36',
                      '0x7a,0x39,0xf8,0x97,0xe0,0x03,0x19,0x2a,0x9f,0x6a,0xf8,0x97'):
            self.assertIn(token, src, token)

    def test_p0_offsets_are_registered_in_abi(self):
        with open(ABI, encoding="utf-8") as f:
            syms = {s["name"]: s for s in json.load(f)["symbols"]}
        want = {
            'lan_join_wait': ('0x200177c', '0xa9bd7bfd', 'func'),
            'lan_join_followup': ('0x20017f8', '0xa9ba7bfd', 'func'),
            'lan_join_followup_pump': ('0x17f7a88', '0xa9bd7bfd', 'func'),
            'lan_join_wait_tick': ('0x11bfdc0', '0xa9ba7bfd', 'func'),
            'lan_join_wait_state': ('0x17e3698', '0xa9be7bfd', 'func'),
            'lan_join_state_base': ('0x565bf40', '0x00000000', 'data'),
            'lan_partystate_reader_patch1': ('0x1248954', '0x940c0fba', 'code'),
            'lan_partystate_reader_patch2': ('0x1248a84', '0x940c0f6e', 'code'),
            'lan_partystate_reader_patch3': ('0x1248a8c', '0x940c0f6c', 'code'),
            'lan_subscription_error_patch': ('0x1e82754', '0x360001a0', 'code'),
            'lan_model_update_error_patch': ('0x1e93848', '0x97f8397a', 'code'),
        }
        for name, (off, sig, kind) in want.items():
            self.assertIn(name, syms, name)
            self.assertEqual(syms[name]["offset"], off, name)
            self.assertEqual(syms[name]["sig"], sig, name)
            self.assertEqual(syms[name]["kind"], kind, name)
        for name in ('lan_join_wait_flag', 'lan_join_wait_tick_arg'):
            self.assertEqual(syms[name]["kind"], "data")
            self.assertEqual(syms[name]["offset"] in ("0xba6f57c", "0x5f7e4f0"), True)



class LobbyKeepGuestWaitTest(unittest.TestCase):
    def test_guest_waits_for_host_before_engine_leave(self):
        g = read(os.path.join(ROOT, 'src', 'lua', 'boot_gate.lua'))
        p = read(os.path.join(ROOT, 'src', 'lua', 'boot_pump.lua'))
        for token in ('Lab.lobbyKeepTick', 'f0a98e9884853762', 'lkShouldWait',
                      'lkMatchOver', 'lkGuest', 'lan-leave', 'lkWaitAt', 'lkOrig',
                      'StopServerAndLeave', 'host did not end match in 20s'):
            self.assertIn(token, g, token)
        self.assertIn('pcall(Lab.lobbyKeepTick)', g)
        self.assertIn('Lab.lobbyKeepTick', p)

class LanGuardAndGuestStatsTest(unittest.TestCase):
    def test_guest_lobby_guards_in_boot_gate_and_hook(self):
        p = read(os.path.join(ROOT, 'src', 'lua', 'boot_pump.lua'))
        g = read(os.path.join(ROOT, 'src', 'lua', 'boot_gate.lua'))
        for token in ('lanGuardTick', 'FenceGroups', 'MainMenuMobile', 'isPartyUIRootDirty',
                      'frontEnd.lobby.partyUIRoot', 'PartyUIRoot.MAIN_MENU',
                      'lan-guard'):
            self.assertIn(token, g, token)
        self.assertIn('pcall(Lab.lanGuardTick,top)', p)

    def test_gueststats_override_and_abi_entry(self):
        src = read(JS)
        for token in ('0xbacf760', '0x180', '0x184', 'labLanGuestStatsArmed',
                      'stats source:', 'Date.now()-labGs.offAt<30000'):
            self.assertIn(token, src, token)
        with open(ABI, encoding='utf-8') as f:
            syms = {s['name']: s for s in json.load(f)['symbols']}
        self.assertEqual(syms['guest_stats_override']['offset'], '0xbacf760')
        self.assertEqual(syms['guest_stats_override']['kind'], 'data')

class LanProbeTimeTest(unittest.TestCase):
    def test_probe_does_not_override_log_timestamp(self):
        src = read(JS)
        self.assertNotIn('return {t:Date.now()', src)
        self.assertIn('return {vm:Number(globalThis.labVmAt||0),inm:', src)
        self.assertIn("log('lan-probe',o)", src)


class LanJoinLeaveFixTest(unittest.TestCase):
    def test_join_cleanup_uses_foreign_inparty_leave_order(self):
        src = read(JS)
        for token in ('0x1244370', '0x12443c0', '0x12445cc', '0x1196d68',
                      '0x2893508', '0x5658320', '0x567b5c8',
                      'labLanJoinLeaveArmed', 'join cleanup: left the old party first', 'labLjLeave(party,tmp)'):
            self.assertIn(token, src, token)
        self.assertNotIn("Interceptor.attach(labLjB.add(0x14c76f8)", src)
        self.assertLess(src.index('labLjLeave(party,tmp);'), src.index("msg:'join cleanup: left the old party first'"))

    def test_join_cleanup_addresses_registered_in_abi(self):
        with open(ABI, encoding='utf-8') as f:
            syms = {s['name']: s for s in json.load(f)['symbols']}
        want = {
            'lan_party_inparty': ('0x1244370', '0xb9400008', 'func'),
            'lan_party_sameparty': ('0x12443c0', '0xb9400008', 'func'),
            'lan_party_leave': ('0x12445cc', '0xd10183ff', 'func'),
            'lan_me': ('0x1196d68', '0xd0025d08', 'func'),
            'lan_leave_reason_make': ('0x2893508', '0xf9400028', 'func'),
            'lan_current_party_ptr': ('0x5658320', '0x00000000', 'data'),
            'lan_leave_reason_value': ('0x567b5c8', '0x775eb5d2', 'data'),
        }
        for name, (off, sig, kind) in want.items():
            self.assertIn(name, syms, name)
            self.assertEqual(syms[name]['offset'], off, name)
            self.assertEqual(syms[name]['sig'], sig, name)
            self.assertEqual(syms[name]['kind'], kind, name)

class LanSessionContinuityTest(unittest.TestCase):
    def test_guest_identity_survives_in_match_vm_and_is_pushed(self):
        gate = read(os.path.join(ROOT, 'src', 'lua', 'boot_gate.lua'))
        patches = {x['id']: x['evidence']['after'] for x in json.loads(read(os.path.join(ROOT, 'src', 'harness', 'patches.json')))['patches']}
        state = patches['lan-state-party-signals']
        self.assertIn("globalThis.labLanSession", state)
        self.assertIn("st.lanGuest='+sGuest", state)
        self.assertIn("st.lanRevision='+sRev", state)
        self.assertIn("ls.lanGuest", gate)
        self.assertIn("ls.lanRevision", gate)
        self.assertIn("return 'guest',n", gate)

    def test_pending_join_is_cancelled_on_vm_change(self):
        src = read(JS)
        self.assertIn("globalThis.labLanCancelJoin('vm change')", src)
        self.assertNotIn("labLanPendingTimer", src)
        self.assertIn("globalThis.labLanPendingJoin=null", src)
        self.assertIn("sess.guest=true;sess.revision++", src)
        self.assertIn("lsess.guest=false", src)
        self.assertIn("cancelled by match start", read(os.path.join(ROOT, 'src', 'lua', 'boot_match.lua')))


class LanV663RootFixTest(unittest.TestCase):
    def test_sidekeep_native_wiring_and_pointer_slots(self):
        src = read(JS)
        c = read(os.path.join(ROOT, "src", "native", "cmodule", "lan_side_keep.c"))
        for token in ("0x1246bf0", "0x209f6f0", "0x5da2db8", "0x5d38d68",
                      "labSkPartySlot", "labSkSetSlot", "labLanSideKeepArmed",
                      "sk_cell:labSkCell,sk_party:labSkPartySlot,sk_set:labSkSetSlot"):
            self.assertIn(token, src, token)
        # Frida CModule symbols 是“符号地址”；数据/函数指针必须先放 8 字节指针槽。
        self.assertIn("labSkPartySlot.writePointer(labSkParties[0])", src)
        self.assertIn("labSkSetSlot.writePointer(labSkBase.add(0x1246bf0))", src)
        self.assertIn("extern void *sk_party;", c)
        self.assertIn("extern void *sk_set;", c)
        for flag in ("0x51ec9", "0x51ec8"):
            self.assertLess(c.index("!*(volatile char *)(p + " + flag + ")"), c.index("((setfn)sk_set)"))
            self.assertIn("p.add(" + flag + ").readU8()===0", src)
        abi = json.loads(read(ABI))["symbols"]
        syms = {s["name"]: s for s in abi}
        for n, off in (("party_set_team", "0x1246bf0"), ("game_frame_tick", "0x209f6f0"),
                       ("party_lobby_global", "0x5da2db8"), ("party_active_alt", "0x5d38d68")):
            self.assertEqual(syms[n]["offset"], off, n)

    def test_vm_state_reset_and_host_wanted_truth(self):
        src = read(JS)
        self.assertIn("globalThis.labLan.resetVm()", src)
        self.assertIn("globalThis.labVmAt", src)
        self.assertIn("Lab.queue.push('lanhost','1')", read(os.path.join(ROOT, "src", "lua", "boot_match.lua")))
        self.assertIn("Lab.queue.push('lanhost','0')", read(os.path.join(ROOT, "src", "lua", "boot_match.lua")))
        self.assertIn("labSkRes.indexOf('lanhost:')", src)
        self.assertIn("labLan.__sidekeepWrapped", src)
        p = json.loads(read(os.path.join(ROOT, "src", "harness", "patches.json")))["patches"]
        by = {x["id"]: x["evidence"]["after"] for x in p}
        self.assertIn("globalThis.labLanHostWanted===true&&b.add(0x5da2db8).add(0x51ec9).readU8()!==0", by["lan-party-host-state"])
        self.assertNotIn("||lanCanRespond()", by["lan-party-host-state"])
        self.assertIn("add(0x51ec8).readU8()!==0", by["lan-party-host-state"])
        self.assertIn("function resetVm(){lastSig='';lastCmd=''", by["lan-reset-vm-state"])
        self.assertIn("return {tick,info:()=>({net,fix,status,servers}),resetVm,refreshNet};", by["lan-reset-vm-state"])

    def test_lan_admin_kick_channel_and_ui_rows(self):
        src = read(JS)
        page = read(os.path.join(ROOT, "src", "lua", "lab_page.lua"))
        pump = read(os.path.join(ROOT, "src", "lua", "boot_pump.lua"))
        for token in ("lanadmin:", "labLanAdminRecv", "0x1457d00", "0x119561c",
                      "0x2893380", "slot2!==slot", "if(!act||!host||zero||slot2!==slot||!same)"):
            self.assertIn(token, src, token)
        for token in ("for k = 1, 12 do", "lan_kick_", ".team'", "iAmHost", "lobby_kick",
                      "lab.lanAdminCmd = msg"):
            self.assertIn(token, page, token)
        self.assertIn("Lab.queue.push('lanadmin',c)", pump)
        syms = {s["name"]: s for s in json.loads(read(ABI))["symbols"]}
        for n, off, sig in (("party_slot_by_xuid", "0x119561c", "0xd10103ff"),
                            ("party_kick_member", "0x1457d00", "0xd10143ff"),
                            ("lobby_error_make", "0x2893380", "0xf9400028")):
            self.assertEqual(syms[n]["offset"], off, n)
            self.assertEqual(syms[n]["sig"], sig, n)


    def test_sidekeep_uses_global_ffa_and_solo_condition(self):
        p = read(os.path.join(ROOT, "src", "lua", "boot_pump.lua"))
        m = read(os.path.join(ROOT, "src", "lua", "boot_match.lua"))
        self.assertIn("ProjectWZMIsFFAMode", p)
        self.assertNotIn("not mpIsFFA(", p)      # boot_page 的文件级 local，在 boot_pump 里是 nil（现场 3508 行）
        self.assertIn("if lanRoomRole()~='guest' and not inGame then want=side end", p)
        self.assertEqual(2, m.count("local lanRole,lanMembers=lanRoomRole(true)"))
        self.assertEqual(2, m.count("if lanRole=='guest' or lanJoinPending() then"))
        self.assertNotIn("guest = (Lobby.AreWePrivatePartyHost()==false)", m)

    def test_difficulty_written_before_the_bot_assign_that_reads_it(self):
        m = read(os.path.join(ROOT, "src", "lua", "boot_match.lua"))
        p = read(os.path.join(ROOT, "src", "lua", "boot_pump.lua"))
        self.assertLess(m.index("rawset(_G,'ProjectWZMMatchDifficulty',state.difficulty)"),
                        m.index("state.thirdPerson=selection.thirdPerson"))
        self.assertLess(p.index("rawset(_G,'ProjectWZMMatchDifficulty',ms0.difficulty)"),
                        p.index("local assign=rawget(_G,'ProjectWZMBotAssign')"))

    def test_br_infil_plunder_node_refresh_is_inside_refresh(self):
        s = read(os.path.join(ROOT, "src", "js", "br_infil.js"))
        a = s.index("  function refresh(){")
        b = s.index("  function setScene(v){", a)
        self.assertIn("if(S.plNode){", s[a:b])

    def test_omap_remove_is_not_synchronous_in_the_pump(self):
        s = read(os.path.join(ROOT, "src", "js", "resource_manager.js"))
        self.assertIn("else if(v==='remove'){R.omapDirty=true;setTimeout", s)



class LanRoomOverlayTest(unittest.TestCase):
    """v6.8 自绘 LAN 房间：预建页内 overlay、MainMenu 回退和 pending join。"""

    def setUp(self):
        self.page = read(os.path.join(ROOT, 'src', 'lua', 'lab_page.lua'))
        self.room = read(os.path.join(ROOT, 'src', 'lua', 'part_lanroom.lua'))
        self.gate = read(os.path.join(ROOT, 'src', 'lua', 'boot_gate.lua'))
        self.match = read(os.path.join(ROOT, 'src', 'lua', 'boot_match.lua'))
        self.clean = read(CLEAN)

    def test_room_part_is_compiled_into_page(self):
        self.assertIn('part_lanroom.lua', self.clean)
        self.assertIn('function M.buildRoom(parent)', self.room)
        self.assertIn('M.lanRoomRoster = partLanRoomRoster', self.room)
        for token in ("'lanroom_gear'", "'lanroom_leave'", "'lanroom_start'",
                      "'lanroom_settings'", "'lanroom_side_'",
                      'SettingsButton', 'sideTeamTick', '__labPinHostTeam',
                      'M.lanRoomRoster', 'waitLbl', '对局结束后房间会保留'):
            self.assertIn(token, self.room, token)

    def test_room_has_settings_and_three_side_options(self):
        # 右下/右上入口与三选项顺序：随机 / 特别小组(2) / 战术核心(1)。
        self.assertIn("roomButton('lanroom_settings', '游戏设置', 830, -443, 200, 58, openSettings", self.room)
        self.assertIn("local sideOpts = { { 'random', '随 机' }, { 2, '特别小组' }, { 1, '战术核心' } }", self.room)
        self.assertIn("lab.rendererOptions.team_side = lab.sideRandom and 0 or lab.side", self.room)
        bootpage = read(os.path.join(ROOT, 'src', 'lua', 'boot_page.lua'))
        self.assertIn("local ts=tonumber(ss.gfx.team_side)\n   if ts==0 then", bootpage)

    def test_room_ui_is_prebuilt_before_menu_returns(self):
        # LUI 的触摸树是 build 时定型的：事后 addElement 的按钮收不到 button_action（本机实测）。
        # build 末尾必须在 return menu 前建好并藏起来，lanRoomTick 只 SetVisible(true)。
        tail = self.page[self.page.rindex('if not closeLayer and type(M.buildRoom) == '):]
        self.assertLess(tail.index('if not closeLayer and type(M.buildRoom) == '), tail.index('return menu'))
        self.assertIn('menu.__labRoomHiddenUI = roomUI', tail)
        self.assertIn('setVisible(roomUI, false)', tail)
        self.assertIn('menu.__labRoomHiddenUI=nil', self.gate)
        self.assertIn('lanRoomShow(pre,true)', self.gate)

    def test_overlay_tick_is_called_from_match_tick_and_window(self):
        self.assertIn('pcall(Lab.lanRoomTick,top)', self.match)
        self.assertIn("nm~='MainMenuMobile' and nm~='labmodeselect'", self.gate)
        self.assertIn('lab.lanRoomJoinAt', self.gate)
        self.assertIn('st.joinAck~=lab.lanJoinSeq', self.gate)
        # 房主绝不能盖 guest 房间层：他要用普通「选择模式」改图/模式。
        self.assertIn("local eligible=(roleName=='guest') or (roleName=='solo' and pending)", self.gate)
        self.assertNotIn('eligible=host or', self.gate)
        # activeParty 的 memberIndex=0 / isMyPlayer 是角色判定的第一证据（老外 lobbyRole）；
        # gate / 房间页 / start / lobbykeep 已共用 ProjectWZMLanRole。
        self.assertIn('memberIndex', self.gate)
        self.assertIn('isMyPlayer', self.gate)
        self.assertIn('if n>1 and seatHost~=nil then host=seatHost else host=lanRoomHostFlag() end', self.gate)
        self.assertIn("rawset(_G,'ProjectWZMLanRole',lanRoomRole)", self.gate)
        self.assertIn('lanRoomRole(true)', self.match)
        self.assertIn('ProjectWZMLanRole', self.room)
        pump = read(os.path.join(ROOT, 'src', 'lua', 'boot_pump.lua'))
        self.assertIn('lanRoomRole()', pump)
        # isMyPlayer 读不到是未知，不是 guest；不能把真 host 强制翻成 guest。
        self.assertIn('elseif mine==false or mine==0 then seatHost=false end', self.gate)
        # 旧 page-stack 入口（会 RequestAddMenu、渲染不出页面）已删除。
        self.assertNotIn('ProjectWZMLanRoomOpen', self.page + self.gate + self.match)

    def test_host_and_join_return_to_mainmenu_where_overlay_buttons_work(self):
        a = self.page.index("button(lanTab, 'lan_host_on'")
        b = self.page.index("button(lanTab, 'lan_host_off'", a)
        self.assertIn("if ok and type(closePage) == 'function' then closePage() end", self.page[a:b])
        self.assertIn('if ok then lab.lanRoomJoinAt = nil end', self.page[a:b])
        j = self.page.index("if (op == 'join' or op == 'joinip') and type(closePage) == 'function'")
        self.assertLess(self.page.index("lab.lanCmdSeq = (tonumber(lab.lanCmdSeq) or 0) + 1"), j)
        # 从 MainMenu 上挂的 overlay 才能拿到 menuInfoStack 里的 MainMenu/tab3 配装入口。
        self.assertIn("mi.name == 'MainMenuMobile' and mi.menu", self.room)
        self.assertIn('local target = (tm and tm.menu) or menu', self.room)
        self.assertIn('ProjectWZMLanStart', self.room)
        self.assertIn('ProjectWZMLanStop', self.room)

    def test_join_cleanup_and_lobby_leave_abi(self):
        syms = {s['name']: s for s in json.loads(read(ABI))['symbols']}
        for n, off, sig in (('lan_guest_leave_ref', '0x118ee8c', '0xd100c3ff'),
                            ('lan_guest_leave', '0x1246174', '0xa9bc7bfd')):
            self.assertIn(n, syms, n)
            self.assertEqual(syms[n]['offset'], off, n)
            self.assertEqual(syms[n]['sig'], sig, n)
        src = read(JS)
        for token in ('lobby_leave', 'labLanGuestLeaveRef', 'labLanGuestLeave', '0x118ee8c', '0x1246174'):
            self.assertIn(token, src, token)
        self.assertIn('ProjectWZMLanRestartPartyAt', self.page)
        # 老外 lobbyFixPriv: guest 主动退房后也要起回自己的私人大厅。
        self.assertIn('ProjectWZMLanRestartPartyAt', self.room)
        self.assertIn('lab.lanRoomLeavingAt = os.time()', self.room)

    def test_state_signals_used_for_room_role_choices(self):
        p = json.loads(read(os.path.join(ROOT, 'src', 'harness', 'patches.json')))['patches']
        by = {x['id']: x['evidence']['after'] for x in p}
        s = by['lan-state-party-signals']
        for token in ('st.partyActive', 'st.partyHost', 'st.canRespond'):
            self.assertIn(token, s, token)
        # 角色判断要读真实 party 状态，不只信 hostWanted 的本地记住状态。
        self.assertIn('lanRoomHostFlag', self.gate)
        # hostWanted 不等于 party 还在：过局后 partyActive=0 时不能再假报“正在应答”。
        self.assertIn('0x5da2db8', by['lan-party-host-state'])
        self.assertIn('0x51ec9', by['lan-party-host-state'])



    def test_join_wait_uses_the_original_state_predicate(self):
        # 0x200177c 原循环的唯一退出条件是 0x17e3698(lc)==2。只有判据成立才走
        # 原函数；否则只跳过第一段等待，走 follow-up + 原第二段标志位循环。
        src = read(JS)
        self.assertIn('var stRet=labLanJoinState(lc);', src)
        self.assertIn('if(stRet===2){', src)
        self.assertIn("state '+stRet+'; original wait", src)
        self.assertIn("state '+stRet+'; wait skipped", src)
        self.assertLess(src.index('if(stRet===2){'), src.index("state '+stRet+'; wait skipped"))
        self.assertLess(src.index("state '+stRet+'; wait skipped"), src.index('labLanJoinFollow(lc)'))
        # 旧的一张表判断和原 join 的无限等待入口都不能再是可达路径。
        self.assertNotIn('var stBase=labLanB.add(0x565bf40)', src)
        self.assertNotIn('if(!stHas){', src)
        # 原函数只在 state==2 分支出现一次；异常路径不能再落到无限等。
        self.assertEqual(src.count('labLanJoinOrig(lc)'), 1)

class LanJoinFixContractTest(unittest.TestCase):
    def setUp(self):
        self.src = read(JS)
        p = json.loads(read(os.path.join(ROOT, "src", "harness", "patches.json")))["patches"]
        self.by = {x["id"]: x["evidence"]["after"] for x in p}

    def test_scan_calls_full_reset_after_clear(self):
        s = self.by["lan-search-full-reset"]
        self.assertIn("const lanFullReset=fn(0xf45d64,'void',[]);", s)
        self.assertIn("lanReset(-1,1);lanFullReset();", s)

    def test_join_request_is_processed_by_the_scan_tick(self):
        arm = self.by["lan-join-inline-clean-record-check"]
        tick = self.by["lan-join-drop-dead-retry"]
        helper = self.by["lan-search-full-reset"]
        self.assertNotIn("setInterval(", arm)
        self.assertNotIn("lanJoin(", arm)
        self.assertIn('sel.choice!==Number(px[3])', arm)
        self.assertIn('x.hostname===pj.host&&x.map===pj.map&&x.mode===pj.mode', tick)
        self.assertIn('matches.length>1', tick)
        self.assertIn('labLanJoinValidated(sessBuf,matches[0].idx,now)', tick)
        self.assertNotIn('labLanPendingTimer', helper + arm + tick)
        self.assertEqual((helper + arm + tick).count('lanJoin('), 1)
        self.assertLess(helper.index('globalThis.labLanJoinPrepare(buf)'), helper.index('lanJoin(0,buf)'))

    def test_join_tick_executes_real_patch_fragments(self):
        r = subprocess.run(['node', os.path.join(ROOT, 'tests', 'js', 'lan_join_tick_test.js')],
                           cwd=ROOT, capture_output=True, text=True, timeout=20)
        self.assertEqual(r.returncode, 0, r.stdout[-800:] + r.stderr[-800:])
        self.assertIn('OK 39 LAN join tick checks', r.stdout)

    def test_host_command_cancels_pending_join(self):
        a = self.src.index("else if(labSkRes.indexOf('lanhost:')===0)")
        b = self.src.index("}else if(labSkRes.indexOf('lanadmin:')===0", a)
        part = self.src[a:b]
        self.assertIn("if(labSkHostOn)try{globalThis.labLanCancelJoin('host request');}catch(e){}", part)
        self.assertLess(part.index('labLanCancelJoin'), part.index('globalThis.labLanHostWanted!==labSkHostOn'))

    def test_inline_cleanup_helper_does_the_work_before_join(self):
        for needle in ("globalThis.labLanJoinPrepare=function(rec){", "labLjInParty(party,me)&1", "labLjSameParty(party,rec)&1", "labLjMk(tmp,v,0x1e)", "labLjLeave(party,tmp)"):
            self.assertIn(needle, self.src)
        self.assertIn('var current=labLjPartySlot.readPointer();', self.src)
        self.assertIn('labLjInParty(current,labLjMe())', self.src)


if __name__ == "__main__":
    unittest.main()