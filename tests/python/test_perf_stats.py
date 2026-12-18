# -*- coding: utf-8 -*-
"""性能尺子块（src/js/perf_stats.js + src/native/cmodule/perf_stats.c）的离线契约测试。

    python tests/python/test_perf_stats.py
    python -m unittest discover -s tests/python -p 'test_*.py'

范围（2026-12-14 收缩后）：
  1) present 帧时间遥测 + dvar/renderer 只读快照；
  2) 默认关闭的 ADPF 会话（libandroid.so，Android 13+，取不到就 no-adpf）。
不再包含 0x188a710 的返回值钳制：分辨率归设置页的 renderPct。

四层：
  1) 装载无副作用、默认关闭、失败原因明确；
  2) C 源码契约（只读、无 replace、无 malloc/printf、ADPF 函数指针表）；
  3) JS 常量与 C #define 的偏移/地址逐项一致；
  4) 内嵌 C 与 src/native/cmodule/perf_stats.c 逐字节一致。
"""
import json
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
JS = os.path.join(ROOT, 'src', 'js', 'perf_stats.js')
C = os.path.join(ROOT, 'src', 'native', 'cmodule', 'perf_stats.c')
DOC = os.path.join(ROOT, 'docs', 'PERF-CMODULE.md')
ABI = os.path.join(ROOT, 'abi', '3.10-cn.json')

# JS A 键 -> C #define；两边必须同址。
ADDR = {
    'present': 'PS_PRESENT_FN',
    'renderer': 'PS_RENDERER_SLOT',
    'fps': 'PS_FPS_SLOT',
    'dv_auto_swap': 'PS_DV_AUTO_SWAP',
    'dv_auto_pipe': 'PS_DV_AUTO_PIPE',
    'dv_stats': 'PS_DV_STATS',
    'dv_manual_fps': 'PS_DV_MANUAL_FPS',
}

# PS 顶层偏移：JS PSO 键 -> C #define。
TOP = {
    'base': 'PS_OFF_BASE',
    'presents': 'PS_OFF_PRESENTS',
    'last': 'PS_OFF_LAST',
    'writes': 'PS_OFF_WRITES',
    'fps_limit': 'PS_OFF_FPS_LIMIT',
    'adpf_on': 'PS_OFF_ADPF_ON',
    'adpf_target': 'PS_OFF_ADPF_TARGET',
    'adpf_session': 'PS_OFF_ADPF_SESSION',
    'adpf_manager': 'PS_OFF_ADPF_MANAGER',
    'adpf_reports': 'PS_OFF_ADPF_REPORTS',
    'adpf_err': 'PS_OFF_ADPF_ERR',
    'adpf_tids': 'PS_OFF_ADPF_TIDS',
    'adpf_last': 'PS_OFF_ADPF_LAST',
    'adpf_get': 'PS_OFF_ADPF_GET',
    'adpf_create': 'PS_OFF_ADPF_CREATE',
    'adpf_set': 'PS_OFF_ADPF_SET',
    'adpf_update': 'PS_OFF_ADPF_UPDATE',
    'adpf_report': 'PS_OFF_ADPF_REPORT',
    'adpf_close': 'PS_OFF_ADPF_CLOSE',
    'ring': 'PS_OFF_RING',
}

# PSEntry 偏移：JS PSE 键 -> C #define。
ENTRY = {
    'seq': 'PS_E_SEQ',
    't': 'PS_E_T',
    'dt': 'PS_E_DT',
    'fps': 'PS_E_FPS',
    'dv': 'PS_E_DV',
    'dt4': 'PS_E_DT4',
    'sw': 'PS_E_SW',
    'ok': 'PS_E_OK',
}

ADPF_API = (
    'APerformanceHint_getManager',
    'APerformanceHint_createSession',
    'APerformanceHint_setThreads',
    'APerformanceHint_updateTargetWorkDuration',
    'APerformanceHint_reportActualWorkDuration',
    'APerformanceHint_closeSession',
)


def read(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


def js_obj(src, name):
    m = re.search(r'var ' + name + r'=\{([^}]*)\}\;', src, re.S)
    if not m:
        raise AssertionError('JS 对象没找到: ' + name)
    return {k: int(v, 0) for k, v in re.findall(r'([A-Za-z0-9_]+)\s*:\s*(0x[0-9a-fA-F]+|\d+)', m.group(1))}


def c_defs(text):
    return {m.group(1): int(m.group(2), 0) for m in re.finditer(
        r'^#define\s+(PS_[A-Z0-9_]+)\s+(0x[0-9a-fA-F]+|\d+)(?:ULL)?\s*$', text, re.M)}


def embedded_c(src):
    # C 正文只认 src/native/cmodule/perf_stats.c（JS 里只剩 C 占位标记）
    assert '/*__C_INCLUDE__:perf_stats.c__*/' in src, 'JS 里没有 C 占位标记'
    with open(C, encoding='utf-8', newline='') as f:
        return f.read()


class SourceTest(unittest.TestCase):
    def test_block_is_self_contained(self):
        src = read(JS)
        self.assertTrue(src.lstrip().startswith('/* labperf'))
        self.assertIn('if(!globalThis.labPerfArmed){', src)
        self.assertIn('globalThis.labPerf=(function(){', src)
        for bad in (' snum(', 'padSet(', 'envHere(', 'b.add(', 'nfp('):
            self.assertNotIn(bad, src, bad)

    def test_load_has_no_side_effects(self):
        """装载那一层（IIFE 之前）不许 attach / 定时器 / 模块查询 / 分配。"""
        src = read(JS)
        head = src[:src.index('globalThis.labPerf=(function(){')]
        for bad in ('Interceptor', 'setInterval', 'setTimeout', 'findModuleByName', 'new CModule', 'Memory.alloc'):
            self.assertNotIn(bad, head, bad)
        self.assertEqual(src.count('setInterval('), 1, '只允许 ADPF 的 500 ms fps_limit 刷新')
        self.assertNotIn('setTimeout(', src)

    def test_default_off(self):
        src = read(JS)
        self.assertIn("if(!want){ S.state='off'; S.why='off'; return {ok:false,why:'off'}; }", src)
        self.assertIn('(globalThis.labPerfOn===true)', src)
        self.assertIn('(globalThis.labPerfAdpf===true)', src)
        self.assertIn('opts.enable', src)
        self.assertIn('opts.adpf', src)
        self.assertIn("adpf:false", src)

    def test_failure_reasons(self):
        src = read(JS)
        for why in ("'no-frida'", "'no-libgame'", "'no-cmodule'",
                    "'cmodule-failed: '", "'cmodule-missing: '", "'attach-failed: '", "'no-adpf'"):
            self.assertIn(why, src, why)
        self.assertIn('for(i=0;i<hooks.length;i++){ try{hooks[i].detach();}', src)
        self.assertIn('S.FN.adpfStop(S.mem)', src)

    def test_no_render_scale_clamp(self):
        """分辨率归 renderPct；本块不许再出现 0x188a710 / rs_leave / ps_cap / replace。"""
        src = read(JS)
        c = read(C)
        for bad in (r'0x188a710', r'\brs_leave\b', r'\bps_cap\b', r'gum_invocation_context_replace_return_value'):
            self.assertNotRegex(src, bad)
            self.assertNotRegex(c, bad)

    def test_hook_addresses_match_c_and_docs(self):
        src = read(JS)
        c = read(C)
        doc = read(DOC)
        a = js_obj(src, 'A')
        d = c_defs(c)
        for key, macro in ADDR.items():
            self.assertIn(key, a, key)
            self.assertIn(macro, d, macro)
            self.assertEqual(a[key], d[macro], key + ' / ' + macro)
            self.assertIn('0x%x' % a[key], doc, 'docs/PERF-CMODULE.md 缺 0x%x' % a[key])

    def test_offsets_match_c(self):
        src = read(JS)
        d = c_defs(read(C))
        pso = js_obj(src, 'PSO')
        pse = js_obj(src, 'PSE')
        for key, macro in TOP.items():
            self.assertIn(key, pso, key)
            self.assertIn(macro, d, macro)
            self.assertEqual(pso[key], d[macro], key + ' / ' + macro)
        for key, macro in ENTRY.items():
            self.assertIn(key, pse, key)
            self.assertIn(macro, d, macro)
            self.assertEqual(pse[key], d[macro], key + ' / ' + macro)
        self.assertEqual(pse['size'], d['PS_ENTRY_BYTES'])

    def test_size_and_ring(self):
        src = read(JS)
        d = c_defs(read(C))
        self.assertEqual(d['PS_RING_N'], 256)
        self.assertEqual(d['PS_ENTRY_BYTES'], 64)
        self.assertEqual(d['PS_OFF_RING'] + 256 * 64, 0x4100)
        self.assertIn('var PS_SIZE=PSO.ring+256*PSE.size;', src)
        pso, pse = js_obj(src, 'PSO'), js_obj(src, 'PSE')
        self.assertEqual(pso['ring'] + 256 * pse['size'], 0x4100)

    def test_c_source_contract(self):
        c = read(C)
        for tok in ('#include <gum/guminterceptor.h>', '#include <glib.h>',
                    'gum_invocation_context_get_listener_invocation_data',
                    'void ps_enter(', 'void ps_leave(', 'int ps_size(void)',
                    'u64 ps_count(void)', 'int ps_read(', 'void ps_reset(void)',
                    'int adpf_start(', 'int adpf_threads(', 'int adpf_stop(',
                    'ps_clock_gettime(1, &t)'):
            self.assertIn(tok, c, tok)
        for bad in ('malloc', 'printf', 'calloc', 'realloc', 'sprintf',
                    'gum_invocation_context_replace_return_value', 'stdio.h', 'stdlib.h'):
            self.assertNotIn(bad, c, bad)
        self.assertIn('ps_entry_size_check', c)
        self.assertIn('ps_size_check', c)

    def test_embedded_c_is_the_c_file(self):
        """JS 里只留占位标记，C 正文只有 src/native/cmodule/perf_stats.c 一份。"""
        self.assertIn('/*__C_INCLUDE__:perf_stats.c__*/', read(JS))
        self.assertEqual(embedded_c(read(JS)), read(C))

    def test_adpf_api_and_no_fallback(self):
        src = read(JS)
        c = read(C)
        for name in ADPF_API:
            self.assertIn(name, src, name)
            self.assertIn(name, c, name)
        self.assertIn("'libandroid.so'", src)
        self.assertIn("return unsupported('no-adpf');", src)
        self.assertIn("if(rc===-2||rc===-5)return unsupported('no-adpf');", src)
        # 只走函数指针，不要 C 侧 extern APerformanceHint_*（否则未请求 ADPF 时链接失败）
        self.assertNotIn('extern .*APerformanceHint_', c)

    def test_adpf_thread_discovery(self):
        src = read(JS)
        for tok in ('/proc/self/task', 'WZM_Main', 'Worker[0-9]+', 'Backend', 'RenderThread',
                    'Process.id', 'return named?out:[main];', 'setInterval(syncFps,500)',
                    'globalThis.labFpsTarget'):
            self.assertIn(tok, src, tok)
        # 不读 dvar 取 fps_limit
        self.assertNotIn('0x5667b18', src[src.index('function fpsLimit'):src.index('function syncFps')])

    def test_status_shape(self):
        src = read(JS)
        for tok in ('p50_us', 'p95_us', 'max_us', 'jank', 'jank_pct', 'samples',
                    'dvar:last?', 'auto_swap', 'manual_fps', 'adpf:{', 'target_ns',
                    'reports', 'fps_limit'):
            self.assertIn(tok, src, tok)

    def test_stop_detaches_everything(self):
        src = read(JS)
        self.assertIn('clearInterval(S.timer)', src)
        self.assertIn('S.hooks=[]; S.mem=null; S.cm=null; S.FN=null; S.out=null;', src)
        self.assertIn('S.adpf=false; S.tids=null; S.tidsPtr=null; S.syms=null;', src)


class AbiTest(unittest.TestCase):
    def test_registered_entries_have_evidence(self):
        """ABI 登记由主代理做；一旦登记，每个地址必须带 sig 或 note，不能裸地址。"""
        if not os.path.exists(ABI):
            self.skipTest('missing abi/3.10-cn.json')
        with open(ABI, encoding='utf-8') as f:
            abi = {s['offset']: s for s in json.load(f).get('symbols', [])}
        src = read(JS)
        for key, addr in js_obj(src, 'A').items():
            key_addr = '0x%x' % addr
            if key_addr not in abi:
                continue
            self.assertTrue(abi[key_addr].get('sig') or abi[key_addr].get('note'),
                            key_addr + ' 缺 sig/note')


if __name__ == '__main__':
    unittest.main(verbosity=2)
