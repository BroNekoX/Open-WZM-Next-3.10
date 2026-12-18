# -*- coding: utf-8 -*-
"""线程优化（src/js/threads.js）的离线契约与行为测试。

    python tests/python/test_threads.py
    python -m unittest discover -s tests/python -p 'test_*.py'

三层：
  1) 源码契约：File.rename 兼容层、配置启动、性能核/小核拓扑、自适应阈值、停止恢复；
  2) clean_base 必须在脚本顶层装载 labthr（File.rename 早于任何 settings-save）；
  3) settings_runtime 的线程分发：boot 时跳过、设置提交后写 config 并启停 labThreads；
  4) 行为：tests/js/threads_test.js 用假 Frida /proc /sys 跑完整启动、绑核、拒绝回退、关闭恢复。
"""
import os
import shutil
import subprocess
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))

import clean_base as C  # noqa: E402  引导体已拆成 src/lua/boot_*.lua，读源码只认这个入口

THREADS = os.path.join(ROOT, 'src', 'js', 'threads.js')
GFX = os.path.join(ROOT, 'src', 'js', 'settings_runtime.js')
CLEAN = os.path.join(ROOT, 'tools', 'clean_base.py')
JS_TEST = os.path.join(ROOT, 'tests', 'js', 'threads_test.js')


def read(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


class SourceTest(unittest.TestCase):
    def test_rename_shim_and_boot_config(self):
        src = read(THREADS)
        for tok in ("typeof File.rename!=='function'", "getExportByName('rename')",
                    'File.rename=function', '/files/config.json', 'cfg.sched===true',
                    'setTimeout(function(){', 'local-settings.json', 'savedThread', 'persistLocal',
                    'globalThis.labSetThreadSetting(local)'):
            self.assertIn(tok, src, tok)

    def test_policy_and_restore(self):
        src = read(THREADS)
        for tok in ('NICE_FRAME=-15', 'NICE_NEAR=-12', 'NICE_WORK=-10',
                    'LOAD_MIN=0.25', 'STREAK_MIN=2', 'IDLE_RATIO=1.25',
                    'sched_setaffinity', 'cpuinfo_max_freq', 'scaling_cur_freq',
                    'Cpus_allowed_list', 'beforeCpus', 'restoreThreads', 'setpriority'):
            self.assertIn(tok, src, tok)
        # 只对两个帧线程做自适应；不能回到全线程绑核（d79c 的教训）。
        self.assertIn("const FRAME=/^(WZM_Main|RenderThread)$/;", src)
        self.assertNotIn('setAffinityAll', src)

    def test_block_runs_at_boot(self):
        cb = read(CLEAN)
        self.assertIn("splice_js_block(js, 'labthr', JS_ANCHOR_BOOT, JS_THREADS)", cb)
        self.assertNotIn("splice_js_block(js, 'labthr', JS_ANCHOR_SETTINGS, JS_THREADS)", cb)

    def test_settings_runtime_thread_contract(self):
        src = read(GFX)
        self.assertIn('function thrSync(gfx, boot)', src)
        self.assertIn('if(boot||!gfx||typeof gfx!==\'object\')return;', src)
        self.assertIn('applyGfx(gfx, true);', src)
        self.assertIn("globalThis.labSetThreadSetting(want)", src)
        self.assertIn('T.apply(want)', src)
        self.assertIn('T.persistLocal(want)', src)
        self.assertNotIn('T.apply(gfx.thread)', src)
        # 线程调度不能在引擎线程写 config.json；写盘必须在 setTimeout(0) 里。
        self.assertIn('setTimeout(function(){', src)

    def test_lua_ui_prefers_saved_local_choice(self):
        src = C.boot_source()
        self.assertIn("type(ss.gfx)=='table' and tonumber(ss.gfx.thread)", src)
        self.assertIn("lab.threadOpt = (tonumber(ss.gfx.thread)==1) and 1 or 0", src)


@unittest.skipUnless(shutil.which('node'), 'needs node')
class BehaviourTest(unittest.TestCase):
    def test_thread_scheduler(self):
        r = subprocess.run([shutil.which('node'), JS_TEST], capture_output=True,
                           text=True, encoding='utf-8', errors='replace')
        self.assertEqual(r.returncode, 0, (r.stdout + r.stderr)[-3000:])
        self.assertIn('OK ', r.stdout)


if __name__ == '__main__':
    unittest.main()
