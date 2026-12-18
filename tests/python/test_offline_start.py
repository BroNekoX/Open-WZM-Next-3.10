# -*- coding: utf-8 -*-
"""v6.6.1 offline-start wiring: static contract checks (no device/network)."""
import json
import os
import sys
import unittest
from pathlib import Path

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
os.chdir(ROOT)
import clean_base as C  # noqa: E402


class OfflineStartTest(unittest.TestCase):
    def setUp(self):
        self.js = Path('src/js/offline_start.js').read_text(encoding='utf-8')
        self.c = Path('src/native/cmodule/offline_start.c').read_text(encoding='utf-8')
        self.page = Path('src/web/index.html').read_text(encoding='utf-8')
        self.abi = json.loads(Path('abi/3.10-cn.json').read_text(encoding='utf-8'))
        self.syms = {s['name']: s for s in self.abi['symbols']}

    def test_wired_to_assembly_with_c_source(self):
        source = Path('tools/clean_base.py').read_text(encoding='utf-8')
        self.assertIn("JS_OFFLINE = js_src('src', 'js', 'offline_start.js')", source)
        self.assertIn('offline_start.c', C.C_INCLUDES)
        self.assertIn('__C_INCLUDE__:offline_start.c__', self.js)
        self.assertIn('JS_ANCHOR_BOOT, JS_OFFLINE', source)

    def test_network_retry_and_lan_fixes(self):
        for needle in ('0x17f5270', 'ff4301d1fd7b01a9', '0x374ccb0', 'ff4306d1fd7b14a9',
                       'offline_bdlan_enter', 'offline_dns_start', 'g_thread_new'):
            self.assertIn(needle, self.js + self.c)
        self.assertIn('nativeWiredStateChanged', self.js)
        self.assertIn('NetworkStateManager', self.js)
        # 已踩：Interceptor 只留函数指针，CModule 被 GC 后 bdlan onEnter 跳到已回收页 → SIGILL。
        self.assertIn('BDL.cm=OFFCM', self.js)

    def test_cdnioff_is_a_real_cache_responder(self):
        for needle in ('Socket.listen', '127.0.0.1', 'cdni.callofduty.com', '0x48df7a4',
                       'CURLOPT', 'cdoSave', 'urls.json', 'Content-Range', 'cdoOffline'):
            self.assertIn(needle, self.js)
        self.assertIn('10002', self.js)  # CURLOPT_URL

    def test_offsets_are_registered_and_signatures_match_local_headers(self):
        sig = {'online_retry': '0xd10143ff', 'bdnet_pump': '0xd10643ff',
               'curl_easy_setopt': '0xd10403ff'}
        for name, want in sig.items():
            self.assertEqual(self.syms[name]['sig'], want)
        self.assertEqual(self.syms['online_retry']['offset'], '0x17f5270')
        self.assertEqual(self.syms['bdnet_pump']['offset'], '0x374ccb0')
        self.assertEqual(self.syms['curl_easy_setopt']['offset'], '0x48df7a4')
        for name in ('online_retry_state', 'online_retry_mode'):
            self.assertEqual(self.syms[name]['kind'], 'data')

    def test_v5_cdn_gate_precedes_fence_and_full_poll(self):
        # v5 根时序：不提前 passPreloginFence；等 CDNI 完成/提示后发出，成功才 markReady。
        self.assertIn("post('sysReady'); FIELDS.forEach(q);", self.page)
        self.assertNotIn('setTimeout(passFence, 1000)', self.page)
        self.assertIn('if (canEnter) { passFence(); if (fenceSent) markReady(); }', self.page)
        self.assertNotIn('quietFrom', self.page)
        self.assertNotIn('ExitInstallStage', self.page)
        self.assertIn('for (var i = 0; i < FIELDS.length; i++) q(FIELDS[i]);', self.page)
        self.assertIn('o.ready === true', self.page)
        self.assertNotIn('CDNICellularDownloadTipClose', self.page)
        self.assertNotIn('skipConfirm', self.page)

    def test_unknown_cdn_state_shows_engine_text_not_a_static_state(self):
        self.assertIn("else if (detailText && detailText !== '—') subText = detailText;", self.page)
        self.assertIn("name.textContent = (detail && detail !== '—') ? (STATE_TEXT[detail] || detail.slice(0, 20)) : ('阶段 ' + n);", self.page)
        self.assertIn("var STATE_TEXT = { CacheValidation: '校验缓存', FetchingEnvironmentConfig: '获取环境配置', FetchingManifest: '获取资源清单', FinalizeFileSystemDB: '准备资源索引', EnterFrontEnd: '进入大厅', Idle: '空闲' };", self.page)
        self.assertNotIn('NAMES[n]', self.page)

    def test_launcher_no_longer_requires_online_cdn_finished_to_show_start(self):
        self.assertNotIn('if (state.isCDNIFinished === true) {\n        markReady();', self.page)
        self.assertIn('var canEnter = modReady || cdnDone() || prompt', self.page)

    def test_v5_full_poll_no_quiet_window_and_mod_ready_status(self):
        self.assertNotIn('quietFrom', self.page)
        self.assertNotIn('pollN - quietFrom', self.page)
        self.assertIn('wzmPolling = true', self.page)
        self.assertIn("if (sizeEl) sizeEl.textContent = modReady ? '大厅已就绪'", self.page)
        self.assertIn('if (o.ready === true) modReady = true;', self.page)


if __name__ == '__main__':
    unittest.main(verbosity=2)
