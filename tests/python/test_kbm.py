# -*- coding: utf-8 -*-
"""键鼠块（src/js/kbm.js）的离线测试。

    python tests/python/test_kbm.py
    python -m unittest discover -s tests/python -p 'test_*.py'

四层：
  1) 源码契约：装载只定义 globalThis.labKbm（顶层没有 attach / 定时器 / 模块查询）、8 个 hook 地址
     与 abi/3.10-cn.json 一一对应、KMO 与内嵌 kbm.c 的 struct KM 同源；
  2) 内嵌的 C 源码与上游 bundle 的 kbm 字段逐字节一致（原文内嵌，不许顺手改）；
  3) 行为：tests/js/kbm_test.js 用假 Frida 跑块本身（未开启不 attach、解析、映射、1:1 视角、关闭 detach）；
  4) 构建接线：clean_base 的 splice + allowed 集合。
"""
import json
import base64
import os
import re
import shutil
import subprocess
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, 'src', 'js', 'kbm.js')
NODE_TEST = os.path.join(ROOT, 'tests', 'js', 'kbm_test.js')
BUNDLE = os.path.join(ROOT, 'ref', 'thirdparty', 'otherwzm', 'wzm_bundle_202612170057.json')
ABI = os.path.join(ROOT, 'abi', '3.10-cn.json')

# hook 地址 -> abi 里的符号名（同一份证据，两边必须对得上）
ADDRS = {
    '0x48a827c': 'ga_onTouchEventNative',
    '0x48a82e0': 'ga_onKeyDownNative',
    '0x48a8338': 'ga_onKeyUpNative',
    '0x48a8058': 'ga_onWindowFocusChangedNative',
    '0x2afc904': 'pad_state_copy',
    '0x4893c38': 'paddleboat_status',
    '0x20e2924': 'pad_view_angles',
    '0x139eb70': 'input_type',
    '0x1f6e05c': 'key_prompt_text',
}


def source():
    with open(SRC, encoding='utf-8') as f:
        return f.read()


def embedded_c(src):
    # C 正文只认 src/native/cmodule/kbm.c（JS 里只剩 C 占位标记）
    assert '/*__C_INCLUDE__:kbm.c__*/' in src, 'JS 里没有 C 占位标记'
    with open(os.path.join(ROOT, 'src', 'native', 'cmodule', 'kbm.c'),
              encoding='utf-8', newline='') as f:
        return f.read()


class SourceTest(unittest.TestCase):
    def test_block_is_self_contained(self):
        """块只认 globalThis，不依赖 base harness 的局部 helper（b / S / snum / nfp）。"""
        src = source()
        self.assertTrue(src.lstrip().startswith('/* labkbm'))
        self.assertIn('if(!globalThis.labKbmArmed){', src)
        self.assertIn('globalThis.labKbm=(function(){', src)
        for bad in (' snum(', 'padSet(', 'envHere(', 'b.add(', 'nfp('):
            self.assertNotIn(bad, src, bad)

    def test_load_has_no_side_effects(self):
        """装载那一层（IIFE 之前）不许出现 attach / 定时器 / 模块查询。"""
        src = source()
        head = src[:src.index('globalThis.labKbm=(function(){')]
        for bad in ('Interceptor', 'setInterval', 'setTimeout', 'findModuleByName', 'new CModule'):
            self.assertNotIn(bad, head, bad)
        # 全块也不许在顶层起定时器：只在 install / press 里
        self.assertEqual(src.count('setInterval('), 1, '只允许 install 里那一个节拍')

    def test_default_off(self):
        src = source()
        self.assertIn("cfg:{keyboard_mouse:0", src)
        self.assertIn("if(!want){ S.state='off'; S.why='off'; return {ok:false,why:'off'}; }", src)
        self.assertIn("(globalThis.labKbmOn===true)", src)
        self.assertIn("return {ok:false,why:'disabled-in-settings'};", src)

    def test_install_failure_reasons(self):
        """CModule 不可用时不许假装可用：三条明确原因 + 不留半挂 hook。"""
        src = source()
        for why in ("'no-frida'", "'no-libgame'", "'no-cmodule'", "'cmodule-failed: '", "'cmodule-missing: '", "'attach-failed: '"):
            self.assertIn(why, src, why)
        self.assertIn('for(i=0;i<hooks.length;i++){ try{hooks[i].detach();}', src)

    def test_hook_addresses_match_abi(self):
        src = source()
        with open(ABI, encoding='utf-8') as f:
            abi = {s['offset']: s for s in json.load(f)['symbols']}
        for addr, name in ADDRS.items():
            self.assertIn(addr, src, '源码里没有 ' + addr)
            self.assertIn(addr, abi, 'abi/3.10-cn.json 没登记 ' + addr)
            self.assertEqual(abi[addr]['name'], name)
            self.assertTrue(abi[addr].get('sig'), addr + ' 缺 sig（首字证据）')

    def test_input_comes_from_gameactivity_natives(self):
        """输入必须来自 GameActivity 的 JNI 原生入口（真 Android 事件），不是猜的偏移。"""
        src = source()
        for tok in ("'getSource'", "'getKeyCode'", "'getRepeatCount'", "'getActionMasked'", "'getButtonState'",
                    "'getAxisValue'", "'getDeviceId'"):
            self.assertIn(tok, src, tok)
        self.assertIn('axis(27), ry=axis(28)', src)   # AXIS_RELATIVE_X / _Y
        self.assertIn('(src&0x101)!==0x101', src)     # SOURCE_KEYBOARD
        self.assertIn('(src&0x2002)!==0x2002', src)   # SOURCE_MOUSE
        self.assertIn('act===3', src)                 # ACTION_CANCEL
        self.assertIn('clearHeld()', src)
        self.assertIn("hasPointerCapture", src)

    def test_km_struct_matches_c(self):
        src = source()
        c = embedded_c(src)
        for tok in ('volatile int buttons;', 'volatile float lx, ly;', 'volatile double msx, msy;',
                    'char txt[20][24];'):
            self.assertIn(tok, c, tok)
        for tok in ('buttons:4', 'lx:8', 'ly:12', 'lt:16', 'rt:20', 'msx:24', 'msy:32', 'kdeg:40',
                    'ads:44', 'ky:48', 'inv:52', 'aiming:56', 'prompt:60', 'look:64', 'seen:68', 'img:72',
                    'txt:128', 'n_type:608', 'last_type:612', 'size:616'):
            self.assertIn(tok, src, tok)

    def test_mouse_look_is_one_to_one(self):
        """1.0 灵敏度 = 0.1 度/count（上游 kdeg = 0.022*4.5*sens）。"""
        src = source()
        self.assertIn('var k=0.022*4.5*sens*(o.aiming?ads:1);', src)
        self.assertIn('return [Number(dy||0)*k*ky*(o.invert?-1:1), -Number(dx||0)*k];', src)

    def test_pointer_capture_is_wired_to_gameactivity(self):
        """指针捕获必须在 GameActivity 的窗口上请求/释放；没有它鼠标会撞屏幕边缘。"""
        src = source()
        for tok in ("setOnCapturedPointerListener", "requestPointerCapture", "releasePointerCapture",
                    "wzm.KbmCapture", "kbCaptured", "keepTarget", "getDecorView",
                    "isFocused", "hasPointerCapture", "getHistoricalAxisValue"):
            self.assertIn(tok, src, tok)
        self.assertNotIn('setPointerIcon', src)
        self.assertEqual(src.count("'getHistorySize'"), 1)
        self.assertRegex(src, r"var KBCAP_DEX='([A-Za-z0-9+/=]+)';")
        m = re.search(r"var KBCAP_DEX='([A-Za-z0-9+/=]+)';" , src)
        raw = base64.b64decode(m.group(1))
        self.assertTrue(raw.startswith(b'dex' + bytes([10]) + b'038'), raw[:8].hex())
        self.assertEqual(len(raw), 772, len(raw))


class EmbeddedCTest(unittest.TestCase):
    @unittest.skipUnless(os.path.exists(BUNDLE), 'needs ref/thirdparty/otherwzm bundle')
    def test_c_source_is_verbatim_from_upstream(self):
        with open(BUNDLE, encoding='utf-8') as f:
            want = json.load(f)['kbm']
        got = embedded_c(source())
        self.assertEqual(len(got), len(want))
        self.assertEqual(got, want)

    def test_c_has_the_hooks_we_attach(self):
        c = embedded_c(source())
        for fn in ('kbm_pad_leave', 'kbm_stat_enter', 'kbm_stat_leave', 'kbm_look_enter', 'kbm_look_leave',
                   'kbm_type_enter', 'kbm_type_leave', 'kbm_key_enter', 'kbm_key_leave'):
            self.assertIn(fn, c, fn)


@unittest.skipUnless(shutil.which('node'), 'needs node')
class BehaviourTest(unittest.TestCase):
    def test_js_semantics(self):
        r = subprocess.run([shutil.which('node'), NODE_TEST], capture_output=True,
                           text=True, encoding='utf-8', errors='replace')
        self.assertEqual(r.returncode, 0, (r.stdout + r.stderr)[-3000:])
        self.assertIn('OK ', r.stdout)


# 构建接线的最小基线形状（与 tests/python/test_clean_base.py 同构）。
BASE = (
    "const LAB_VER='d199';\n"
    "/* original page source: see ProjectWZMPageSource */\n"
    'const LAB_PAGE_LUA="-- old page";\n'
    'const defaultLua="-- old body";\n'
    "var whitelist={tex:[1,3],smooth:[0,1],uiScale:[0.5,1],hz:[100,800]};\n"
    "log('script-start',{log:'v3'});\n"
    "globalThis.labCombatCfg=s.combat;\n"
    "const cur=s;\n"
    "if(installed||m.name!=='libgame.so')return;installed=true;\n"
    "pre+=(globalThis.labSettingsLua||'');\n"
    "function pump(){\n"
    "   if(status===0&&result.startsWith('equipment-save:'))result=globalThis.labSaveEquipment(result.slice(15));\n"
    "   if(status===0&&result.startsWith('settings-save:')){globalThis.labSaveSettings(result.slice(14));result='settings-save-committed';}\n"
    "   if(status===0&&result.startsWith('local-create-match-lobby:')){globalThis.lab310CreateMatch();}\n"
    "}\n"
    "pre+='rawset(_G,\"ProjectWZMPageSource\",'+JSON.stringify(devPage||LAB_PAGE_LUA)+');';\n"
    "globalThis.labPumpGate={cb:pumpCb,cm:gate,ctl:LAB_CTL,orig:orig};\n"
    "try{globalThis.labStateWrite('js-start');}catch(_){}\n"
    "const orig=Interceptor.replaceFast(b.add(0x47ded18),gate.lab_pcall);\n"
)
BODY = "local x = 1\nreturn 'ok:' .. tostring(x)\n"
PAGE = "local M = {}\nM.build = function()\n  return 1\nend\nreturn M\n"
EXTRA = ',fps_limit:[-1,1000],i_fps_limit:[-1,64]'


def wired():
    try:
        return 'kbm.js' in open(os.path.join(ROOT, 'tools', 'clean_base.py'), encoding='utf-8').read()
    except OSError:
        return False


@unittest.skipUnless(wired(), 'clean_base 接线没进仓')
class SpliceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        sys.path.insert(0, os.path.join(ROOT, 'tools'))
        os.chdir(ROOT)
        import clean_base as C
        cls.C = C
        cls.res = C.assemble_harness(BASE, BODY, PAGE, EXTRA, with_js=True, probe=False,
                                     oldmap=False, brd=True, patches=())
        cls.js = cls.res['js']

    def test_block_present_and_allowed(self):
        self.assertIn('labkbm', self.res['made'])
        self.assertIn('labkbm', self.C.generated_names(self.js))
        # allowed 集合里没登记会 FAIL 在 check_assembled 的『标记块配对』
        allowed = {'labfix', 'labinfil', 'labfps', 'labfpsget', 'labgfx', 'labkbm', 'labthr', 'labperf',
                  'labgpu', 'labbrrequest', 'labbrcapacity', 'labbrready', 'labgrade', 'labfg', 'labglyph', 'labengfix', 'labpool', 'labsndrep', 'lablanfix', 'labfixedbots', 'labbotdmg', 'labname', 'laboffline',
                  'labfatal', 'labpumpsafe', 'labscenegate'}
        self.assertLessEqual(set(self.C.generated_names(self.js)) - set(['labbrdir']), allowed)

    def test_after_the_pump_dispatch_anchor(self):
        """锚点在泵的分派里（result 在同一作用域），不能在脚本顶层。"""
        a = self.js.index(self.C.JS_ANCHOR_SETTINGS)
        b = self.js.index('GENERATED:labkbm:begin')
        self.assertLess(a, b)

    def test_idempotent(self):
        again = self.C.assemble_harness(self.js, BODY, PAGE, EXTRA, patches=())
        self.assertEqual(again['js'], self.js)
        self.assertFalse(any(again['made'].values()), again['made'])

    def test_controlled_regions_restore(self):
        self.assertEqual(self.C.mask_controlled(self.js, EXTRA),
                         self.C.mask_controlled(BASE, ''))


if __name__ == '__main__':
    unittest.main(verbosity=2)
