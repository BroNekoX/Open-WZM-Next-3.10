# -*- coding: utf-8 -*-
"""基线源补丁回归：配装存储已由 v2 树换回 otherwzm records（补丁顺序固定）。

只做只读文本与 Node 语法验证；行为测试在 tests/python/test_equipment_records.py。
"""
import copy
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
os.chdir(ROOT)
import harness_patches as HP  # noqa: E402

BASELINE_JS = os.path.join(ROOT, 'unpacked', 'harness', 'baseline.js')
HAS_BASELINE = os.path.exists(BASELINE_JS)


def _read_baseline():
    with open(BASELINE_JS, encoding='utf-8', newline='') as f:
        return f.read()


BASE = _read_baseline() if HAS_BASELINE else None
PATCH = next(p for p in HP.PATCHES if p['id'] == 'equipment-store-otherwzm-records')
BEFORE = PATCH['evidence']['before']
AFTER = PATCH['evidence']['after']
FIRST_LINE, LAST_LINE = 1212, 1355
SOURCE = 'unpacked/harness/baseline.js:%d-%d' % (FIRST_LINE, LAST_LINE)
needs_baseline = unittest.skipUnless(HAS_BASELINE, 'needs unpacked/harness/baseline.js')

ALL_IDS = ['equipment-store-otherwzm-records', 'boot-retry-reset-counters',
           'pump-lost-reset-vm', 'combat-ammo-firearms-only', 'crash-export-tail-ldir',
           'crash-export-frames24', 'crash-export-last-ldir', 'combat-freeze-bots-def',
           'combat-freeze-bots-default', 'lan-party-host-state', 'lan-reset-vm-state',
           'android10-exception-probe', 'br-difficulty-normalize', 'br-difficulty-lua',
           'br-96-squads', 'lan-request-state', 'lan-state-party-signals',
           'pump-frame-owner', 'pump-remove-pcall-hook',
           'lan-search-full-reset', 'lan-join-inline-clean-record-check',
           'lan-join-drop-dead-retry', 'settings-valid-primary', 'settings-verified-commit',
           'pump-frame-delay', 'pump-ready-delay', 'pump-boot-compile', 'pump-ui-source',
           'pump-page-argument', 'crash-export-complete', 'pump-error-context',
           'diagnostic-process-sample', 'diagnostic-memory-tick', 'crash-export-first-line',
           'texture-native-state', 'texture-native-listener', 'diagnostic-exit-stage']


def _patch_copy():
    return copy.deepcopy(PATCH)


def _registry_doc(patches=None, schema=1):
    return {'schema': schema, 'kind': 'baseline-source-patch',
            'patches': [_patch_copy()] if patches is None else patches}


def _load_doc(doc):
    with tempfile.TemporaryDirectory() as td:
        path = os.path.join(td, 'patches.json')
        with open(path, 'w', encoding='utf-8') as f:
            json.dump(doc, f, ensure_ascii=False)
        return HP.load(path)


class RegistryTest(unittest.TestCase):
    def test_registry_ids_and_reviewed(self):
        self.assertEqual(HP.ids(), ALL_IDS)
        self.assertEqual(set(HP.REVIEWED), set(HP.ids()))
        self.assertEqual(PATCH['evidence']['source'], SOURCE)
        self.assertNotIn('equip-setpath-parent-value', HP.ids())

    def test_describe_is_manifest_ready(self):
        d = HP.describe()
        self.assertEqual(len(d), len(ALL_IDS))
        self.assertEqual(set(d[0]), {'id', 'reason', 'source', 'before_sha256',
                                      'after_sha256', 'before_chars', 'after_chars'})
        self.assertEqual(d[0]['id'], PATCH['id'])
        self.assertEqual(d[0]['before_sha256'], hashlib.sha256(BEFORE.encode()).hexdigest())
        self.assertEqual(d[0]['after_sha256'], hashlib.sha256(AFTER.encode()).hexdigest())
        blob = json.dumps(d, ensure_ascii=False)
        self.assertNotIn(BEFORE, blob)
        self.assertNotIn(AFTER, blob)

    @needs_baseline
    def test_lan_snapshot_is_not_read_on_frame_thread(self):
        js = HP.apply(BASE)
        lan = js[js.index('const labLan=(function(){'):js.index('globalThis.labLan=labLan;')]
        self.assertNotIn('readNet()', lan[lan.index('function tick(L)'):lan.index('function refreshNet()')])
        self.assertEqual(1, lan.count('net=readNet()'))

    @needs_baseline
    def test_lan_single_submitter_and_state_ack(self):
        js = HP.apply(BASE)
        lan = js[js.index('const labLan=(function(){'):js.index('globalThis.labLan=labLan;')]
        self.assertEqual(lan.count('lanJoin('), 1)
        self.assertNotIn('autoIp', lan)
        self.assertNotIn('retryIdx', lan)
        self.assertIn('if(call(L,1,1,0)===0&&call(L,0,1,0)===0)lastSig=sig;', lan)

    def test_single_dispatch_owner(self):
        p = next(p for p in HP.PATCHES if p['id'] == 'pump-remove-pcall-hook')
        for token in ('gate.lab_pcall', 'Interceptor.replaceFast', 'Interceptor.attach', 'labPumpAt('):
            self.assertIn(token, p['evidence']['before'])
            self.assertNotIn(token, p['evidence']['after'])

    @needs_baseline
    def test_log_export_preserves_samples_and_complete_records(self):
        js = HP.apply(BASE)
        sample = js[js.index('function labProcessSample('):js.index('function labProp(')]
        export = js[js.index('globalThis.labExportLogs=function()'):js.index('\n};',js.index('globalThis.labExportLogs=function()'))+3]
        tick = next(p['evidence']['after'] for p in HP.PATCHES if p['id']=='diagnostic-memory-tick')
        code = r"""
const assert=require('assert/strict');
const LAB_LOG_OLD='prev', LAB_LOG='current', LAB_VER='test', LDIR='/test/', dir='/test/';
const labLog={sess:1,t0:1,dropped:0,bytes:40}, LAB_HEARTBEAT=new Set(), LAB_QUIET=new Set();
const history=JSON.stringify({frames:'a'.repeat(5000),end:'intact'});
const labProp=()=>'',labLogFlush=()=>{},labThreads={apply(){}};
let report, timer, sample, lines='{"event":"first"}\n', mode=1;
function File(){this.write=s=>report=s;this.close=()=>{};}
File.readAllText=p=>{
 if(p==='/proc/self/status'){
  if(!mode)throw Error('test');
  return 'Name:\tWZM\nVmRSS:\t  131072 kB\nThreads:\t  121\n';
 }
 if(p===LAB_LOG)return lines;
 if(p.endsWith('/crash-last.json'))return history;
 return '';
};
function setInterval(f,n){assert.equal(n,60000);timer=f;}
function log(event,o){sample=o;lines+=JSON.stringify({event,...o})+'\n';}
""" + sample + tick + '\n' + export + r"""
timer();assert.deepEqual(sample,{rss:128,thr:121});
assert.ok(labExportLogs().endsWith('WZM-logs.txt'));
assert.ok(report.includes('{"event":"first"}'));
assert.ok(report.includes('{"event":"mem","rss":128,"thr":121}'));
assert.ok(report.includes(history));
lines='z'.repeat(300000)+'\n{"event":"new"}\n';
labExportLogs();assert.ok(report.includes('{"event":"new"}'));assert.ok(!report.includes('zzzz'));
mode=0;timer();assert.deepEqual(sample,{rss:null,thr:null});
"""
        subprocess.run(['node','-'],input=code,text=True,encoding='utf8',check=True,timeout=20)

    def test_exit_summary_is_bounded_and_does_not_expose_save_payloads(self):
        hook = next(p for p in HP.PATCHES if p['id']=='diagnostic-exit-stage')['evidence']['after']
        code = """
const assert=require('assert/strict');
let event, callback;
const Interceptor={attach(p,h){callback=h.onEnter;}},labLog=e=>event=e;
const Process={getModuleByName:()=>({getExportByName:k=>k})};
const Thread={backtrace:()=>[1]},Backtracer={ACCURATE:1},loc=x=>x;
globalThis.labLastResult='player-name:PRIVATE';
globalThis.labRing=Array(8).fill('4ms pump equipment-save:PRIVATE');
""" + hook + """
callback([{toInt32:()=>0}]);
assert.equal(event.recent.length,5);
assert.equal(event.code,0);assert.equal(event.stage,'player-name');
assert.ok(!JSON.stringify(event).includes('PRIVATE'));
assert.deepEqual(event.stack,[1]);
"""
        subprocess.run(['node','-'],input=code,text=True,encoding='utf8',check=True,timeout=20)

    def test_load_rejects_missing_file(self):
        with tempfile.TemporaryDirectory() as td:
            with self.assertRaises(HP.PatchError):
                HP.load(os.path.join(td, 'nope.json'))

    def test_load_rejects_bad_json(self):
        with tempfile.TemporaryDirectory() as td:
            path = os.path.join(td, 'patches.json')
            with open(path, 'w', encoding='utf-8') as f:
                f.write('{')
            with self.assertRaises(HP.PatchError):
                HP.load(path)

    def test_reject_bad_schema(self):
        with self.assertRaises(HP.PatchError):
            _load_doc(_registry_doc(schema=2))
        with self.assertRaises(HP.PatchError):
            _load_doc({'schema': 1, 'patches': []})

    def test_reject_unknown_patch_id(self):
        p = _patch_copy()
        p['id'] = 'arbitrary-patch'
        with self.assertRaises(HP.PatchError):
            _load_doc(_registry_doc([p]))

    def test_reject_digest_drift(self):
        p = _patch_copy()
        p['evidence']['after'] = AFTER + '\n;'
        with self.assertRaises(HP.PatchError):
            _load_doc(_registry_doc([p]))

    def test_reject_duplicate_and_extra_fields(self):
        p = _patch_copy()
        with self.assertRaises(HP.PatchError):
            _load_doc(_registry_doc([p, copy.deepcopy(p)]))
        p = _patch_copy()
        p['note'] = 'extra'
        with self.assertRaises(HP.PatchError):
            _load_doc(_registry_doc([p]))

    def test_reject_bad_evidence(self):
        p = _patch_copy()
        del p['evidence']['source']
        with self.assertRaises(HP.PatchError):
            _load_doc(_registry_doc([p]))
        p = _patch_copy()
        p['evidence']['extra'] = 'x'
        with self.assertRaises(HP.PatchError):
            _load_doc(_registry_doc([p]))

    def test_reject_empty_reason(self):
        p = _patch_copy()
        p['reason'] = '  '
        with self.assertRaises(HP.PatchError):
            _load_doc(_registry_doc([p]))

    def test_reject_before_equals_after(self):
        p = _patch_copy()
        p['evidence']['after'] = p['evidence']['before']
        with self.assertRaises(HP.PatchError):
            _load_doc(_registry_doc([p]))


class ApplyRestoreTest(unittest.TestCase):
    def test_apply_rejects_arbitrary_js(self):
        with self.assertRaises(HP.PatchError):
            HP.apply('const unrelated = 1;\n')
        with self.assertRaises(HP.PatchError):
            HP.restore('const unrelated = 1;\n')

    def test_empty_explicit_patches_is_a_noop(self):
        text = 'const unrelated = 1;\n'
        self.assertEqual(HP.apply(text, ()), text)
        self.assertEqual(HP.restore(text, ()), text)

    @needs_baseline
    def test_before_is_real_baseline_1212_1355(self):
        lines = BASE.split('\n')
        self.assertEqual('\n'.join(lines[FIRST_LINE - 1:LAST_LINE]), BEFORE)
        self.assertEqual(BASE.count(BEFORE), 1)
        import clean_base as C
        self.assertEqual(hashlib.sha256(BASE.encode('utf-8')).hexdigest(), C.BASE_HARNESS_SHA256)
        self.assertEqual(len(BASE.encode('utf-8')), C.BASE_HARNESS_BYTES)

    @needs_baseline
    def test_apply_changes_only_that_span(self):
        i = BASE.index(BEFORE)
        patched = HP.apply(BASE, (PATCH,))
        self.assertEqual(patched, BASE[:i] + AFTER + BASE[i + len(BEFORE):])
        self.assertNotEqual(patched, BASE)
        self.assertEqual(patched.count(AFTER), 1)
        self.assertNotIn(BEFORE, patched)

    @needs_baseline
    def test_apply_is_idempotent_and_restore_is_inverse(self):
        once = HP.apply(BASE)
        self.assertEqual(HP.apply(once), once)
        self.assertEqual(HP.restore(once), BASE)
        self.assertEqual(HP.restore(BASE), BASE)
        self.assertEqual(HP.apply(HP.restore(once)), once)

    @needs_baseline
    def test_explicit_patches_argument(self):
        one = (PATCH,)
        i = BASE.index(BEFORE)
        self.assertEqual(HP.apply(BASE, one), BASE[:i] + AFTER + BASE[i + len(BEFORE):])
        self.assertEqual(HP.restore(HP.apply(BASE, one), one), BASE)
        self.assertEqual(HP.ids(one), ['equipment-store-otherwzm-records'])

    @needs_baseline
    def test_after_is_records_model_not_v2_tree(self):
        self.assertIn('const records=new Map(), pending=new Map();', AFTER)
        self.assertIn('globalThis.labSaveEquipment', AFTER)
        self.assertIn('wzm-1797-equipment-v1', AFTER)
        self.assertIn('wzm-310-equipment-v2', AFTER)  # 仅一次性迁移旧档
        self.assertNotIn('setPath', AFTER)
        self.assertNotIn('MAX_LEAVES', AFTER)

    @needs_baseline
    def test_other_patches_still_present(self):
        patched = HP.apply(BASE)
        self.assertIn("if(status===-1){labUiBoot.invalidate('guide');return;}", patched)
        self.assertIn("if(status===-1){labUiBoot.invalidate('pump');return;}", patched)
        self.assertNotIn('boot-push-throttled', patched)

    @needs_baseline
    def test_reject_absent_and_half_matches(self):
        with self.assertRaises(HP.PatchError):
            HP.apply(BASE.replace(BEFORE, '/* replaced */', 1))
        half_before = BASE.replace(BEFORE, BEFORE[:-1], 1)
        self.assertNotIn(BEFORE, half_before)
        self.assertNotIn(AFTER, half_before)
        with self.assertRaises(HP.PatchError):
            HP.apply(half_before)
        half_after = HP.apply(BASE).replace(AFTER, AFTER[:-1], 1)
        with self.assertRaises(HP.PatchError):
            HP.apply(half_after)
        with self.assertRaises(HP.PatchError):
            HP.restore(half_after)

    @needs_baseline
    def test_reject_duplicate_before_or_after(self):
        with self.assertRaises(HP.PatchError):
            HP.apply(BASE + '\n' + BEFORE)
        patched = HP.apply(BASE)
        with self.assertRaises(HP.PatchError):
            HP.apply(patched + '\n' + AFTER)
        with self.assertRaises(HP.PatchError):
            HP.restore(patched + '\n' + AFTER)

    @needs_baseline
    def test_reject_before_and_after_together(self):
        patched = HP.apply(BASE)
        with self.assertRaises(HP.PatchError):
            HP.apply(patched + '\n' + BEFORE)
        with self.assertRaises(HP.PatchError):
            HP.restore(patched + '\n' + BEFORE)


if __name__ == '__main__':
    unittest.main(verbosity=2)
