# -*- coding: utf-8 -*-
"""佛丹斯科开局门禁与延迟起图的离线回归。

1. CDN 包必须 status==5 才算装好；3/4 只是过渡状态。
2. BR 的 1.5 s StartPrivateMatch 只允许发起它的那一代回调执行。
3. StartPrivateMatch 抛错时必须回到 idle，不能停在 loading。
4. 引擎已经接手后的慢加载不能被 20 s 兜底复位（Verdansk 加载常超过 20 s）。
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


def boot_source():
    import clean_base
    return clean_base.boot_source()


def block(src, start, end):
    a = src.index(start)
    b = src.index(end, a) + len(end)
    return src[a:b]


class SourceContractTest(unittest.TestCase):
    def test_gate_requires_installed_status(self):
        s = boot_source()
        self.assertIn('if pstatus==5 then installed=true end', s)
        self.assertNotIn('pack.status>=3', s)
        self.assertIn('local gate={\'ready=0\'}', s)

    def test_br_start_is_generation_guarded_and_registered_before_generic_tick(self):
        s = boot_source()
        self.assertLess(s.index("Lab.tick.add('br-start',tickBrStart)"), s.index('local function tickMatchStart()'))
        a = s.index('local function tickBrStart()')
        b = s.index("Lab.tick.add('br-start',tickBrStart)", a)
        br = s[a:b]
        self.assertIn("if state.phase~='startPending' or state.mode~='br' then return nil end", br)
        self.assertIn("if (state.gen or 0)~=gen or state.phase~='loading' or state.started then return end", br)
        self.assertIn("local ok,err=pcall(MP_COMMON.StartPrivateMatch,0)", br)
        self.assertLess(br.index("state.started=true"), br.index("pcall(MP_COMMON.StartPrivateMatch,0)"))
        self.assertIn("state.phase='idle';state.started=nil;state.startedAt=nil;state.botsFixed=nil", br)
        self.assertIn("state.cancel=function()", s)
        cancel = s[s.index('state.cancel=function()'):s.index('local function start(menu)', s.index('state.cancel=function()'))]
        self.assertIn('state.gen=(state.gen or 0)+1', cancel)

    def test_timeout_never_resets_an_engine_owned_start(self):
        s = boot_source()
        self.assertIn('if not state.sawGame and not state.started and state.phase~="idle"', s)
        a = s.index('if not state.sawGame and not state.started and state.phase~="idle"')
        b = s.index('return "local-play:reset-idle"', a)
        block_text = s[a:b]
        self.assertIn('state.gen=(state.gen or 0)+1', block_text)
        self.assertIn('clearGfxReplayMarks()', block_text)
        # Starting a new attempt must invalidate work left by the previous attempt.
        start = s[s.index('local function start(menu)'):s.index('local function clearGfxReplayMarks()')]
        self.assertIn('state.gen=(state.gen or 0)+1', start)
        a = s.index('if state.sawGame and not inGame')
        b = s.index('return "local-play:ready-again"', a)
        self.assertIn('state.gen=(state.gen or 0)+1', s[a:b])


@unittest.skipUnless(lupa is not None, 'needs lupa')
class VerdanskGateBehaviourTest(unittest.TestCase):
    STUB = r"""
local packs={}
local CDNI={}
local function n(t,h) return function() return packs end end
local LUI={UIText={new=function()
 return {SetAnchorsAndPosition=function() end,SetFont=function() end,SetFontSize=function() end,
         SetAlignment=function() end,setText=function(self,s) self.text=s end,RemoveFromParent=function() end}
end},Alignment={Center=0}}
local FONTS={PrimaryBold={File='bold'},GetFont=function(f) return f end}
_1080p=1
local state={map='mp_mgl_verdansk'}
local hints,waits=0,0
local menu={}
menu.addElement=function(self,e) hints=hints+1 menu.last=e end
menu.Wait=function(self,ms) waits=waits+1 return {onComplete=function() end} end
local function run(packStatus)
 packs={{type=4,map='0x43f09a1075a2731e',status=packStatus,totalSize=100,downloadedSize=100,index=1}}
 hints,waits=0,0
 local result=(function()
__GATE__
 return 'continue'
 end)()
 return result, hints, waits, rawget(_G,'ProjectWZMVerdanskLog') or ''
end
"""
    @classmethod
    def setUpClass(cls):
        s = boot_source()
        a = s.index('  if state.map=="mp_mgl_verdansk" then\n   local installed=false')
        b = s.index('\n end\n state.phase="hosting"', a)
        hint = s[s.index(' local function showBrHint(message)'):s.index(' local selection=ProjectWZMLocalCustomization', s.index(' local function showBrHint(message)'))]
        cls.gate = hint + s[a:b + len('\n end')]

    def run_gate(self, status):
        src = self.STUB.replace('__GATE__', self.gate)
        lua = lupa.LuaRuntime()
        lua.execute(src)
        run = lua.execute(src + '\nreturn run')
        return run(status)

    def test_status_three_and_four_are_not_ready(self):
        for status in (0, 1, 2, 3, 4, -1):
            result, hints, waits, log = self.run_gate(status)
            self.assertEqual(result, True, status)
            self.assertEqual(hints, 1, status)
            self.assertTrue(log.startswith('ready=0|'), (status, log))
            self.assertIn('status=%d' % status, log)

    def test_installed_status_five_continues_start(self):
        result, hints, waits, log = self.run_gate(5)
        self.assertEqual(result, 'continue')
        self.assertEqual(hints, 0)
        self.assertTrue(log.startswith('ready=1|'), log)


@unittest.skipUnless(lupa is not None, 'needs lupa')
class BrStartCallbackBehaviourTest(unittest.TestCase):
    HARNESS = r"""
local now=os.time()
local calls={waits={},assign=0,starts=0,logs={},cleared=0}
local state={phase='startPending',mode='br',map='mp_mgl_verdansk',squadSize=2,playerCount=32,
             difficulty=1,gen=7,pendingAt=now-2,startedAt=now-2}
local menu={Wait=function(self,ms) local w={ms=ms}; calls.waits[#calls.waits+1]=w return w end}
local top={menu=menu}
local LUI={FlowManager={GetFlowManager=function() return {} end,GetStackTop=function() return top end}}
local Lab={tick={add=function(name,fn) calls.name=name calls.fn=fn end},
           queue={push=function(k,v) calls.message=k..':'..v end},
           log=function(kind,obj) calls.logs[#calls.logs+1]=kind..':'..tostring(obj) end}
local function clearGfxReplayMarks() calls.cleared=calls.cleared+1 end
ProjectWZMBrAssign=function(total) calls.assign=calls.assign+1 return 'brbots:'..tostring(total) end
MP_COMMON={StartPrivateMatch=function() calls.starts=calls.starts+1 if calls.fail then error('engine rejected') end end}
__TICK__
local cancelSrc=function() return state.cancel end
__CANCEL__
local function timeoutFn()
 return function()
__TIMEOUT__
 end
end
return {
 tick=calls.fn, state=state, calls=calls, menu=menu, top=top, Lab=Lab,
 timeout=timeoutFn(), cancel=cancelSrc(),
}
"""
    @classmethod
    def setUpClass(cls):
        s = boot_source()
        cls.tick = block(s, 'local function tickBrStart()', 'Lab.tick.add(\'br-start\',tickBrStart)')
        a = s.rindex('state.cancel=function()')
        b = s.index('\nlocal function start(menu)', a)
        cls.cancel = s[a:b]

    def env(self):
        # lua.execute does not return the final table; run through a wrapper instead.
        src = self.HARNESS.replace('__TICK__', self.tick).replace('__CANCEL__', self.cancel)
        s = boot_source()
        a = s.index('if not state.sawGame and not state.started and state.phase~="idle"')
        b = s.index('return "local-play:reset-idle"', a)
        timeout = s[a:b] + 'return "local-play:reset-idle"\n end'
        src = src.replace('__TIMEOUT__', timeout)
        src = 'local __env=(function()\n' + src + '\nend)()\nreturn __env'
        lua = lupa.LuaRuntime()
        return lua.execute(src)

    def test_schedules_once_and_sets_started_only_at_engine_handoff(self):
        env = self.env()
        r = env.tick()
        self.assertEqual(str(r), 'local-play:match-start-queued')
        self.assertEqual(str(env.state.phase), 'loading')
        self.assertIsNone(env.state.started)
        self.assertEqual(len(list(env.calls.waits.values())), 1)
        self.assertEqual(env.calls.waits[1].ms, 1500)
        self.assertEqual(env.calls.assign, 1)
        # loading no longer matches this tick; no duplicate wait can be queued
        self.assertIsNone(env.tick())
        wait = env.calls.waits[1]
        wait.onComplete()
        self.assertEqual(env.calls.starts, 1)
        self.assertTrue(env.state.started)
        self.assertEqual(env.calls.message, 'local-play:started:true:br')
        self.assertEqual(str(env.state.phase), 'loading')
        # duplicate delivery of the same timer callback is ignored
        wait.onComplete()
        self.assertEqual(env.calls.starts, 1)

    def test_engine_owned_slow_load_is_not_reset_after_twenty_seconds(self):
        env = self.env()
        env.tick()
        env.calls.waits[1].onComplete()
        env.state.startedAt = int(env.state.startedAt) - 120
        self.assertIsNone(env.timeout())
        self.assertEqual(str(env.state.phase), 'loading')
        self.assertTrue(env.state.started)

    def test_pre_engine_wait_times_out_and_its_late_callback_is_ignored(self):
        env = self.env()
        env.tick()
        wait = env.calls.waits[1]
        env.state.startedAt = int(env.state.startedAt) - 120
        self.assertEqual(str(env.timeout()), 'local-play:reset-idle')
        self.assertEqual(str(env.state.phase), 'idle')
        g = env.state.gen
        wait.onComplete()
        self.assertEqual(env.calls.starts, 0)
        self.assertEqual(env.state.gen, g)

    def test_cancel_invalidates_scheduled_start(self):
        env = self.env()
        env.tick()
        wait = env.calls.waits[1]
        self.assertTrue(env.cancel())
        self.assertEqual(str(env.state.phase), 'idle')
        self.assertIsNone(env.state.started)
        wait.onComplete()
        self.assertEqual(env.calls.starts, 0)

    def test_engine_exception_returns_to_idle_and_logs(self):
        env = self.env()
        env.tick()
        env.calls.fail = True
        env.calls.waits[1].onComplete()
        self.assertEqual(env.calls.starts, 1)
        self.assertEqual(str(env.state.phase), 'idle')
        self.assertIsNone(env.state.started)
        self.assertIsNone(env.state.startedAt)
        self.assertIn('engine rejected', str(env.state.error))
        logs = list(env.calls.logs.values())
        self.assertTrue(any('start-callback' in str(x) and 'engine rejected' in str(x) for x in logs), logs)


if __name__ == '__main__':
    unittest.main(verbosity=2)
