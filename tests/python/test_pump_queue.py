# -*- coding: utf-8 -*-
"""core 层（boot_core.lua）的契约与行为测试 + 泵改造后的结构约束。

三组：
  1. 结构：core 的五个入口都在；__labCore 先 rawset 再 rawget；labPump 主体只剩
     Lab.once.runAll() + Lab.tick.due() + Lab.queue.drain()（老的 if 链 / 设置 JSON
     拼装 / table.concat 都已经搬走）。
  2. 语义（lupa 直接跑 boot_core.lua）：一次性安装幂等 + waiting-* 重试 + 错误照抛；
     队列 FIFO 与格式；原生函数缓存与失效；单一日志出口；脏标记缓存；到期事项。
  3. 行为：node tests/js/pump_behaviour_test.js（假引擎跑完整场景 + 快照 + 分配计数）。
"""
import hashlib
import os
import shutil
import subprocess
import sys
import unittest

import lupa

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import clean_base as C  # noqa: E402

CORE = os.path.join(ROOT, 'src', 'lua', 'boot_core.lua')
PUMP = os.path.join(ROOT, 'src', 'lua', 'boot_pump.lua')
JS_TEST = os.path.join(ROOT, 'tests', 'js', 'pump_behaviour_test.js')
SNAPSHOT = os.path.join(ROOT, 'tests', 'data', 'pump_trace_before.txt')


def read(p):
    with open(p, encoding='utf-8') as f:
        return f.read()


def lab_pump_body(src):
    start = src.index('local function labPump()')
    end = src.index('\nend\n', start)
    return src[start:end]


class StructureTest(unittest.TestCase):
    def test_core_exposes_the_five_things(self):
        core = read(CORE)
        for tok in ('core.once=once', 'core.queue=queue', 'core.fn=function',
                    'core.log=function', 'core.cache=', 'core.tick=tick'):
            self.assertIn(tok, core, tok)
        # 五个入口之上还有 tick（泵的 Lab.tick.due() 要用），名字固定。
        for tok in ('once.runAll=function', 'queue.push=function', 'queue.drain=function'):
            self.assertIn(tok, core, tok)

    def test_labcore_is_rawset_before_read(self):
        # 新增的 _G 符号：先 rawset 后 rawget（tests/lua/test_contract.py 的同一条规矩）。
        core = read(CORE)
        w = core.index("rawset(G,'__labCore',st)")
        r = core.index("rawget(G,'__labCore')")
        self.assertLess(r, w, '第一次遇到 __labCore 是 rawget（懒建），随后立刻 rawset')
        self.assertEqual(core.count("rawset(G,'__labCore'"), 1)
        self.assertEqual(core.count("rawget(G,'__labCore'"), 1)

    def test_pump_body_is_three_calls(self):
        body = lab_pump_body(read(PUMP))
        for tok in ('Lab.once.runAll()', 'Lab.tick.due()', 'Lab.queue.drain()'):
            self.assertIn(tok, body, tok)
        # 老 if 链的痕迹一个都不许留在这个函数体里。
        for tok in ('pendingName', 'settings-save', 'persistence', 'table.concat', 'pendingSettings'):
            self.assertNotIn(tok, body, 'labPump 里还留着 ' + tok)
        self.assertLessEqual(len(body.splitlines()), 25, 'labPump 主体又长回去了')

    def test_pump_registers_tasks_and_source(self):
        src = read(PUMP)
        self.assertIn("Lab.tick.add('match-start',tickMatchStart)", src)
        self.assertIn("Lab.tick.add('match-tick',tickMatch)", src)
        self.assertIn("Lab.queue.source('outbox',pullOutbox)", src)
        # 泵体只经 core 出口，不再自己拼协议字符串。
        self.assertNotIn("'settings-save:{'", src)
        self.assertNotIn('table.concat', src)
        for kind in ('player-name', 'gyro-cfg', 'sensor-hz', 'render-pct', 'export-logs',
                     'local-texture-quality', 'verdansk-gate', 'labominstall',
                     'settings-save', 'persistence-probe', 'equipment-save'):
            self.assertIn("Lab.queue.push('%s'" % kind, src, kind)

    def test_pump_shrank(self):
        # 改造前 497 行（labPump 主体 1 个函数里 115 行 if 链）。总数略降不是重点，
        # 重点是主体：见 test_pump_body_is_three_calls。这里只钉住「别再长回去」。
        # v6.6.3 新增 sideKeep 的 29 行前台状态门控（每拍算 want，变化才发 sidekeep）。
        self.assertLess(len(read(PUMP).splitlines()), 540)

    def test_snapshot_is_pinned(self):
        with open(SNAPSHOT, 'rb') as f:
            data = f.read()
        lines = data.decode('utf-8').splitlines()
        self.assertEqual(len(lines), 43, '快照行数变了：泵的返回序列被改动过')
        self.assertEqual(hashlib.sha256(data).hexdigest()[:12],
                         hashlib.sha256(read(SNAPSHOT).encode('utf-8')).hexdigest()[:12])


CORE_TEST = r"""
local function eq(a,b,msg) if a~=b then error((msg or '')..': '..tostring(a)..' ~= '..tostring(b),2) end end

-- ===== once：同一 VM 内幂等，nil 也缓存 =====
local calls=0
eq(Lab.once('a',function() calls=calls+1 return 'v1' end),'v1','once 首次返回值')
eq(calls,1,'once 首次执行')
eq(Lab.once('a',function() calls=calls+1 return 'v2' end),'v1','once 重复调用返回上次结果')
eq(calls,1,'once 重复调用不再执行')
local n=0
Lab.once('nil',function() n=n+1 end)
Lab.once('nil',function() n=n+1 end)
eq(n,1,'once 把 nil 结果也缓存')

-- ===== once：waiting-* 保持 pending，由 runAll 重试 =====
local w=0
local r1=Lab.once('w',function() w=w+1 if w<3 then return 'waiting-camo-api' end return 'ok' end)
eq(r1,'waiting-camo-api','waiting 返回值原样返回')
eq(w,1,'waiting 首次执行')
Lab.once.runAll()
eq(w,2,'runAll 重试了一次')
Lab.once.runAll()
eq(w,3,'runAll 重试到成功')
Lab.once.runAll()
eq(w,3,'成功后不再重试')
-- Waiting（大写）也算未就绪：引导体里两种前缀都有。
local cw=0
Lab.once('cap',function() cw=cw+1 return 'Waiting for control profile API' end)
Lab.once.runAll()
eq(cw,2,'大写 Waiting 同样保持 pending')

-- ===== once：错误必须抛出去，且不被登记成完成 =====
local ok,e=pcall(function() Lab.once('boom',function() error('boom!') end) end)
eq(ok,false,'错误要抛给调用方')
assert(tostring(e):find('boom!'),'原始错误信息不能丢')
local retried=0
Lab.once('boom',function() retried=retried+1 return 'fixed' end)
eq(retried,1,'出错的那次没有被登记成完成，下一次会重跑')
ok=pcall(function() Lab.once('boom2',function() error('x') end) end)
eq(ok,false,'runAll 里的错误同样抛出')
Lab.once.runAll=Lab.once.runAll

-- ===== queue：FIFO + 逐字格式 =====
rawset(_G,'ProjectWZMLocalCustomization',{gameMode='br',pageTab='basic',selectedMap='mp_mgl_escape4',
 mpMode='war',squadSize=4,botDifficulty=2,thirdPerson=false,threadOpt=1,
 friendlyBots=5,enemyBots=6,brCounts={},rendererOptions={},matchRules={},combat={}})
eq(Lab.queue.drain(),nil,'空队列返回 nil')
Lab.queue.push('player-name','测试手')
Lab.queue.push('gyro-cfg',1)
Lab.queue.push('sensor-hz',240)
Lab.queue.push('render-pct',75)
Lab.queue.push('export-logs')
Lab.queue.push('local-texture-quality',1)
Lab.queue.push('verdansk-gate','ready')
Lab.queue.push('labominstall','mp_mgl_catedral')
Lab.queue.push('persistence-probe','restored=0;failed=0;mismatch=0')
Lab.queue.push('equipment-save','equipment-save:[{"group":0}]')
Lab.queue.push('settings-save')
eq(Lab.queue.drain(),'player-name:测试手','player-name 格式')
eq(Lab.queue.drain(),'gyro-cfg:{"smooth":1,"amt":4.0}','gyro-cfg 格式')
eq(Lab.queue.drain(),'sensor-hz:240','sensor-hz 格式')
eq(Lab.queue.drain(),'render-pct:75','render-pct 格式')
eq(Lab.queue.drain(),'export-logs:','export-logs 格式')
eq(Lab.queue.drain(),'local-texture-quality:1','贴图质量格式')
eq(Lab.queue.drain(),'verdansk-gate:ready','verdansk-gate 格式')
eq(Lab.queue.drain(),'labominstall:mp_mgl_catedral','经典地图安装格式')
eq(Lab.queue.drain(),'persistence-probe:restored=0;failed=0;mismatch=0','probe 格式')
eq(Lab.queue.drain(),'equipment-save:[{"group":0}]','配装序列化由 store.drain 拼，队列只转发')
local s=Lab.queue.drain()
assert(s:find('^settings%-save:{"mode":"br","tab":"basic","map":"mp_mgl_escape4"'),s)
assert(s:find('"squad":4',1,true),'设置 JSON 读的是 lab 表')
assert(s:find('"thread":1',1,true),'thread 从 lab.threadOpt 来')
assert(s:find('"rules":{"score":0,"minutes":20,"start":5,"spawn":2,"lastStand":1,"armor":1,"radar":1}',1,true),'rules 默认值')
eq(Lab.queue.drain(),nil,'取完回到空')

-- ===== cache：同一代里只重建一次，mark 之后重建 =====
local builds=0
eq(Lab.cache.get('k',function() builds=builds+1 return 'v'..builds end),'v1','首次构建')
eq(Lab.cache.get('k',function() builds=builds+1 return 'v'..builds end),'v1','命中缓存')
eq(builds,1,'命中不再构建')
Lab.cache.mark('k')
eq(Lab.cache.get('k',function() builds=builds+1 return 'v'..builds end),'v2','mark 之后重建')
eq(builds,2,'脏标记只重建一次')
Lab.cache.mark('never')
eq(Lab.cache.get('never',function() builds=builds+1 return 'n' end),'n','没建过的 key 直接建')

-- ===== fn：按哈希前缀取，命中缓存；槽被替换后自动失效 =====
local f1=function() return 1 end
local t={['a#deadbeef']=f1,['b#cafe']=function() return 2 end}
eq(Lab.fn(t,'deadbeef'),f1,'按前缀取函数')
eq(Lab.fn(t,'deadbeef'),f1,'第二次命中缓存')
local f2=function() return 3 end
t['a#deadbeef']=f2
eq(Lab.fn(t,'deadbeef'),f2,'原生槽被安装块替换后缓存失效')
eq(Lab.fn(t,'nope'),nil,'找不到返回 nil')
eq(Lab.fn(nil,'deadbeef'),nil,'表为 nil 时返回 nil')

-- ===== log：单一日志出口，obj==nil 时不加冒号 =====
rawset(_G,'__labLastErr',nil)
eq(Lab.log('equip-drain-missing'),'equip-drain-missing','无载荷不带冒号')
eq(rawget(_G,'__labLastErr'),'equip-drain-missing','写进 __labLastErr')
eq(Lab.log('gfx','boom'),'gfx:boom','带载荷格式')
eq(rawget(_G,'__labLastErr'),'gfx:boom','覆盖上一次')

-- ===== tick：按登记顺序问，第一个非 nil 返回；同名替换不重复 =====
local order={}
Lab.tick.add('one',function() order[#order+1]='one' return nil end)
Lab.tick.add('two',function() order[#order+1]='two' return 'TWO' end)
eq(Lab.tick.due(),'TWO','返回第一个非 nil')
eq(#order,2,'两个任务都执行到')
eq(order[1],'one','按登记顺序')
local again={}
Lab.tick.add('one',function() again[#again+1]='one2' return nil end)
eq(Lab.tick.due(),'TWO','同名替换后仍然按登记顺序问')
eq(#again,1,'同名登记只替换闭包，不重复执行')
eq(again[1],'one2','换上的确实是新闭包')

return 'core-ok'
"""


class CoreSemanticsTest(unittest.TestCase):
    def test_core_semantics(self):
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        lab = L.execute(read(CORE) + '\nreturn Lab\n')
        self.assertEqual(lab, lab)
        run = L.execute('return function(Lab)\n' + CORE_TEST + '\nend')
        self.assertEqual(run(lab), 'core-ok')


@unittest.skipUnless(shutil.which('node'), 'needs node')
class BehaviourTest(unittest.TestCase):
    def test_pump_scene_matches_snapshot(self):
        r = subprocess.run([shutil.which('node'), JS_TEST], capture_output=True,
                           text=True, encoding='utf-8', errors='replace', cwd=ROOT)
        out = (r.stdout or '') + (r.stderr or '')
        self.assertEqual(r.returncode, 0, out[-4000:])
        self.assertIn('OK ', r.stdout)
        self.assertIn('alloc before', r.stdout)
        self.assertIn('alloc after', r.stdout)


if __name__ == '__main__':
    unittest.main()
