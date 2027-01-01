# -*- coding: utf-8 -*-
"""高级画质后端（src/js/settings_runtime.js）的离线测试。

    python tests/python/test_settings_runtime.py
    python -m unittest discover -s tests/python -p 'test_*.py'

两层：
  1) 源码契约：12 个 dvars 键/哈希/桶号（哈希 %% 0x36fc 的静态算术）、只写节点内存
     （不出现 "#x" 名字串、Dvar API、Interceptor）、500 ms 节拍、settings-save 消费点；
  2) 行为：tests/js/settings_runtime_test.js 用假 Frida 内存模型把块跑起来，验证类型
     0/1/5/9、int lo/hi、enum count、latched、值不变不写、负值恢复原值、节点晚到接上。

构建接线（clean_base 的 splice + allowed 集合）由 lead 落地；接线没进仓时第 3 组测试跳过。
"""
import os
import re
import shutil
import subprocess
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, 'src', 'js', 'settings_runtime.js')
FPS_SRC = os.path.join(ROOT, 'src', 'js', 'fps_cap.js')
NODE_TEST = os.path.join(ROOT, 'tests', 'js', 'settings_runtime_test.js')

# gfx 键 -> 上游 dvars 段的 16 位注册表键（bundle.keys 第 9 列；gfx-mod §4.1）。
EXPECT = {
    'shader_quality': 'b96259c923b7ac85',
    'lighting': 'e3f56fe404e467cb',
    'shadow_cascades': '6d194d6c7f21172e',
    'texture_filter': 'c89d1f42b13d341c',
    'aa_mode': 'd2a2a59552643885',
    'smaa_quality': '7b374f8d8b8f7d8e',
    'engine_upscaler': 'fa96a2168c519506',
    'upscale_quality': '19e76c718fbb7351',
    'ao_mode': 'a2745f0302a0d8df',
    'ao_quality': 'aea2a028c757852f',
    'reflections': '96831d6a7b80c1e0',
    'colorblind': '3e3a6b203eb7c47a',
}


def source():
    with open(SRC, encoding='utf-8') as f:
        return f.read()


def table(src):
    rows = re.findall(r"\{k:'([a-z_]+)',h:'([0-9a-f]+)',b:(0x[0-9a-f]+)\}", src)
    return [(k, h, int(b, 16)) for k, h, b in rows]


class SourceTest(unittest.TestCase):
    def test_twelve_register_keys(self):
        rows = table(source())
        self.assertEqual(len(rows), 12, rows)
        self.assertEqual({k: h for k, h, _ in rows}, EXPECT)

    def test_bucket_is_hash_mod_table_size(self):
        """桶号必须等于 uint64(哈希) % 0x36fc：填错只会静默找不到节点，测试要抓住。"""
        for k, h, b in table(source()):
            self.assertEqual(b, int(h, 16) % 0x36fc, k)

    def test_no_name_string_hash(self):
        """两套编码不能互填：注册表后端里不许出现 "#x" 名字串或 Dvar API。"""
        src = source()
        for bad in ("'#x'", '"#x"', 'Dvar.', 'Interceptor'):
            self.assertNotIn(bad, src)
        # game_shadow_quality / game_visual_quality 的 d13c…/7cd7… 是名字片段，不是节点键。
        self.assertNotIn('d13c379878f78cae', src)
        self.assertNotIn('7cd753216ba4e393', src)

    def test_registry_layout_and_types(self):
        src = source()
        for tok in ('0x626ccd8', '0x36fc', 'T_TYPE=0x15', 'T_LO=0x18', 'T_HI=0x1c',
                    'T_CUR=0x28', 'T_LAT=0x38', 'if(ty===1)', 'if(ty===0)', 'if(ty===5||ty===9)',
                    'readU8()===cur.readU8()', 'readU32()===cur.readU32()', 'return -3', 'return -2'):
            self.assertIn(tok, src, tok)

    def test_semantics(self):
        src = source()
        self.assertIn('const PERIOD=600;', src)
        # >=0 写真值（0 是真实关闭）；<0 清 want 并在下一拍恢复覆盖前的值
        self.assertIn('if(v<0)', src)
        self.assertIn('delete S.want[e.h]', src)
        self.assertIn('S.orig[e.h]=snap(n)', src)
        self.assertIn('put(n,o)', src)
        # 单一 settings 路由在 clean_base：块自己不解析消息，冷启动只读一次盘
        self.assertNotIn("result.startsWith('settings-save:')", src)
        self.assertEqual(src.count('File.readAllText'), 1)
        # settings-save 先到 -> boot 不拿旧盘覆盖；同一个 gfx 对象交给 labfps
        self.assertIn('S.submitted=true', src)
        self.assertIn('if(!S.submitted)', src)
        self.assertIn('globalThis.labFpsPendingGfx=gfx', src)
        self.assertIn('globalThis.labFps.apply(gfx)', src)
        # 节点换代：恢复只认 S.orig 的最新引用，绝不写上一代的值
        self.assertIn('S.orig[e.h]===o', src)
        # 空闲快路径：没有 wanted/orig 时连模块都不查
        self.assertIn('function active()', src)

    def test_fps_shares_boot_gfx(self):
        """fps_cap 不再自己读盘：冷启动 gfx 由 labgfx 传一次；hook 守卫字保持不变。"""
        with open(FPS_SRC, encoding='utf-8') as f:
            fps = f.read()
        self.assertNotIn('readAllText', fps)
        self.assertIn('labGfxBootGfx', fps)
        self.assertIn('labFpsPendingGfx', fps)
        for tok in ('0x209f6f0', '0x1449cec', '0x567e3e4',
                    '0x29afb6c', '0x1449cd8', '0x567e3e0'):
            self.assertIn(tok, fps, tok)
        # 帧目标和显示刷新率都交给原生分发器；不在每帧 JS 回调里改寄存器。
        self.assertNotIn('Interceptor.attach(', fps)
        self.assertIn('D.fps(RA,T,RRRA,SENT,S.target,logOnMismatch);', fps)

    def test_boot_off_pump_thread(self):
        """盘读 + 定时器都进 setTimeout(0)；泵里只挂模块（fps 的同一套路）。"""
        src = source()
        self.assertIn('setTimeout(function(){ try{boot();}', src)
        self.assertIn('setInterval(function(){ try{tick();}', src)
        self.assertIn('S.timer=setInterval', src)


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
        return 'settings_runtime.js' in open(os.path.join(ROOT, 'tools', 'clean_base.py'), encoding='utf-8').read()
    except OSError:
        return False


@unittest.skipUnless(wired(), 'clean_base 接线由 lead 落地（见交付说明里的 splice 片段）')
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
        self.assertIn('labgfx', self.res['made'])
        self.assertIn('labgfx', self.C.generated_names(self.js))

    def test_before_settings_save_consumption(self):
        """必须在 settings-save 被 labSaveSettings 消费之前（和 labfpsget 谁先谁后都行）。"""
        a = self.js.index('GENERATED:labgfx:begin')
        b = self.js.index("labSaveSettings(result.slice(14))")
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
