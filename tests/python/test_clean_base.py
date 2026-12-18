# -*- coding: utf-8 -*-
"""clean_base 拼装纯函数的回归测试。离线、不读基线 apks、不装包、不碰设备。

    python tests/python/test_clean_base.py
    python -m unittest discover -s tests/python -p 'test_*.py'
"""
import importlib.util
import json
import os
import shutil
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
os.chdir(ROOT)
import clean_base as C  # noqa: E402

BODY = "local x = 1\nreturn 'ok:' .. tostring(x)\n"
PAGE = "local M = {}\nM.build = function()\n  return 1\nend\nreturn M\n"
EXTRA = ",fps_limit:[-1,1000],i_fps_limit:[-1,64]"

# 最小基线形状：LAB_PAGE_LUA 有消费者（devPage||LAB_PAGE_LUA）、有泵分派锚点
# （settings-save / equipment-save / local-create-match-lobby 三处）、有 GFX 白名单、
# 有泵闸门符号（用来断言拼装不会动它）。
BASE = (
    "const LAB_VER='d199';\n"
    "/* original page source: see ProjectWZMPageSource */\n"
    'const LAB_PAGE_LUA="-- old page";\n'
    'const defaultLua="-- old body";\n'
    "var whitelist={tex:[1,3],smooth:[0,1],uiScale:[0.5,1],hz:[100,800]};\n"
    "log('script-start',{log:'v3'});\n"
    "function pump(){\n"
    "   if(status===0&&result.startsWith('equipment-save:'))result=globalThis.labSaveEquipment(result.slice(15));\n"
    "   if(status===0&&result.startsWith('settings-save:')){globalThis.labSaveSettings(result.slice(14));result='settings-save-committed';}\n"
    "   if(status===0&&result.startsWith('local-create-match-lobby:')){globalThis.lab310CreateMatch();}\n"
    "}\n"
    "pre+='rawset(_G,\"ProjectWZMPageSource\",'+JSON.stringify(devPage||LAB_PAGE_LUA)+');';\n"
    "globalThis.labPumpGate={cb:pumpCb,cm:gate,ctl:LAB_CTL,orig:orig};\n"
    "const orig=Interceptor.replaceFast(b.add(0x47ded18),gate.lab_pcall);\n"
)

# 默认拼装的块集合（含战区导演 labbrdir；它挂在起图那一拍之后）。
DEFAULT_BLOCKS = {'labfix', 'labinfil', 'labfps', 'labfpsget', 'labbrdir', 'labgfx', 'labkbm', 'labthr', 'labperf',
                  'labgpu', 'labglyph', 'labpool', 'labsndrep', 'lablanfix', 'labfixedbots', 'labbotdmg', 'labname', 'laboffline'}


def assemble(**kw):
    args = dict(gfx_extra=EXTRA, with_js=True, probe=False, oldmap=False, patches=())
    args.update(kw)
    return C.assemble_harness(BASE, BODY, PAGE, **args)


class AssembleTest(unittest.TestCase):
    def test_page_embedded_once(self):
        res = assemble()
        js = res['js']
        self.assertEqual(js.count(json.dumps(PAGE, ensure_ascii=False)), 1)
        self.assertEqual(js.count(json.dumps(BODY, ensure_ascii=False)), 1)
        q, end = C.literal_span(js, 'LAB_PAGE_LUA')
        self.assertEqual(json.loads(js[q:end]), PAGE)
        q, end = C.literal_span(js, 'defaultLua')
        self.assertEqual(json.loads(js[q:end]), BODY)

    def test_no_page_prefix_in_body(self):
        """回归：页面曾被 rawset 前缀重复塞进引导体，会让 dev_page.lua 热更被覆盖。"""
        js = assemble()['js']
        self.assertNotIn('rawset(_G,"ProjectWZMPageSource"', BODY)
        self.assertEqual(js.count('ProjectWZMPageSource'), BASE.count('ProjectWZMPageSource'))
        self.assertIn('devPage||LAB_PAGE_LUA', js)

    def test_default_blocks(self):
        res = assemble()
        self.assertEqual(set(res['made']), DEFAULT_BLOCKS)
        js = res['js']
        self.assertEqual(js.count('/* GENERATED:labfix:begin */'), 1)
        self.assertEqual(js.count('/* GENERATED:labfix:end */'), 1)
        self.assertEqual(set(C.generated_names(js)), DEFAULT_BLOCKS)

    def test_labfps_in_allowed_blocks(self):
        """labfps / labfpsget 是默认允许块；关掉 JS 时一个都不许出现，getter 必须在 settings 分派之前。"""
        res = assemble()
        self.assertEqual(set(C.generated_names(res['js'])), DEFAULT_BLOCKS)
        self.assertIn('0x209f6f0', C.block_text(res['js'], 'labfps'))
        self.assertIn('result.startsWith(\'settings-save:\')', C.block_text(res['js'], 'labfpsget'))
        self.assertLess(res['js'].index('/* GENERATED:labfpsget:begin */'),
                        res['js'].index('/* GENERATED:labfps:begin */'))
        self.assertEqual(assemble(with_js=False)['made'], {})
        self.assertEqual(C.generated_names(assemble(with_js=False)['js']), [])

    def test_brd_switch(self):
        """labbrdir 挂在 globalThis.lab310CreateMatch();} 之后；关掉或锚点缺失都必须有明确行为。"""
        off = assemble(brd=False)
        self.assertNotIn('labbrdir', off['made'])
        self.assertEqual(set(off['made']), DEFAULT_BLOCKS - {'labbrdir'})
        broken = BASE.replace("globalThis.lab310CreateMatch();}", "globalThis.lab310CreateMatch();")
        with self.assertRaises(SystemExit):
            C.assemble_harness(broken, BODY, PAGE, EXTRA, patches=())

    def test_oldmap_and_probe_blocks(self):
        res = assemble(probe=True, oldmap=True)
        self.assertEqual(set(C.generated_names(res['js'])),
                         DEFAULT_BLOCKS | {'labjs', 'labom', 'labompatch', 'labominstall', 'labprobe',
                                           'labresbridge', 'labresad', 'labrespump'})

    def test_nojs_has_no_blocks(self):
        res = assemble(with_js=False)
        self.assertEqual(res['made'], {})
        self.assertEqual(C.generated_names(res['js']), [])

    def test_idempotent(self):
        once = assemble()['js']
        twice = assemble()['js']
        self.assertEqual(once, twice)
        again = C.assemble_harness(once, BODY, PAGE, EXTRA, patches=())
        self.assertEqual(again['js'], once)
        self.assertFalse(any(again['made'].values()), again['made'])

    def test_gfx_extra_once(self):
        js = assemble()['js']
        self.assertEqual(js.count(C.GFX_MARK + EXTRA), 1)

    def test_pure_ignores_env(self):
        saved = {k: os.environ.get(k) for k in ('LAB_OLDMAP', 'LAB_PROBE', 'LAB_NOJS')}
        try:
            os.environ['LAB_OLDMAP'] = '1'
            os.environ['LAB_PROBE'] = '1'
            os.environ['LAB_NOJS'] = '1'
            res = assemble(with_js=True, probe=False, oldmap=False)
            self.assertEqual(set(res['made']), DEFAULT_BLOCKS)
            self.assertNotIn('labompatch', res['js'])
        finally:
            for k, v in saved.items():
                if v is None:
                    os.environ.pop(k, None)
                else:
                    os.environ[k] = v

    def test_controlled_regions_restore_to_base(self):
        js = assemble()['js']
        self.assertEqual(C.mask_controlled(js, EXTRA), C.mask_controlled(BASE, ''))

    def test_labfix_pin(self):
        js = assemble()['js']
        blk = C.block_text(js, 'labfix')
        self.assertIsNotNone(blk)
        self.assertEqual(C._sha(blk), C.LABFIX_SHA256)
        for token in ('0x3b54ef0', '0x97fff9ee', '0xd503201f'):
            self.assertIn(token, blk)

    def test_pump_gate_unchanged(self):
        js = assemble()['js']
        for token in ('labPumpGate', 'b.add(0x47ded18)', 'LAB_CTL'):
            self.assertEqual(js.count(token), BASE.count(token), token)
        for name in ('labfix', 'labinfil'):
            blk = C.block_text(js, name) or ''
            for token in ('labPumpGate', '0x47ded18', 'LAB_CTL'):
                self.assertNotIn(token, blk, (name, token))

    def test_block_conflict_is_error(self):
        js = assemble()['js']
        tampered = js.replace("log('leave-call-nop',{})", "log('leave-call-nop',{x:1})", 1)
        self.assertNotEqual(tampered, js)
        with self.assertRaises(SystemExit):
            C.assemble_harness(tampered, BODY, PAGE, EXTRA, patches=())

    def test_half_marker_is_error(self):
        js = assemble()['js'].replace('/* GENERATED:labinfil:end */', '')
        with self.assertRaises(SystemExit):
            C.assemble_harness(js, BODY, PAGE, EXTRA, patches=())

    def test_missing_anchor_is_error(self):
        broken = BASE.replace(C.JS_ANCHOR_SETTINGS, 'if(false){}')
        with self.assertRaises(SystemExit):
            C.assemble_harness(broken, BODY, PAGE, EXTRA, patches=())

    def test_manifest(self):
        real_baseline = C.baseline
        C.baseline = lambda: 'abi/baseline.json'
        try:
            res = assemble()
            man = C.manifest(res, BASE, BODY, PAGE, 'b.lua', 'p.lua', EXTRA)
        finally:
            C.baseline = real_baseline
        for key in ('baseline_harness_sha256', 'body_sha256', 'page_sha256',
                    'harness_sha256', 'harness_bytes', 'blocks', 'flags', 'patches', 'labfix_sha256'):
            self.assertIn(key, man)
        self.assertEqual(man['harness_sha256'], res['sha256'])
        self.assertEqual(man['blocks'], res['made'])

    @unittest.skipUnless(importlib.util.find_spec('lupa'), 'needs lupa')
    def test_assembled_lua_compiles(self):
        lupa = __import__('lupa')
        js = assemble()['js']
        q, end = C.literal_span(js, 'defaultLua')
        lupa.LuaRuntime().compile(json.loads(js[q:end]))
        q, end = C.literal_span(js, 'LAB_PAGE_LUA')
        lupa.LuaRuntime().compile(json.loads(js[q:end]))

    @unittest.skipUnless(shutil.which('node') and importlib.util.find_spec('lupa'),
                         'needs node + lupa')
    def test_check_assembled_passes(self):
        import tempfile
        res = assemble()
        with tempfile.TemporaryDirectory() as td:
            results = C.check_assembled(BASE, res, EXTRA, BODY, PAGE, checkdir=td, verify_base=False)
            self.assertTrue(os.path.exists(os.path.join(td, 'harness.js')))
        bad = [r for r in results if not r['ok']]
        self.assertEqual(bad, [], bad)
        self.assertGreaterEqual(len(results), 10)


if __name__ == '__main__':
    unittest.main(verbosity=2)
