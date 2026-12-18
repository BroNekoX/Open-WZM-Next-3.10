# -*- coding: utf-8 -*-
"""基线源补丁回归：配装存储已由 v2 树换回 otherwzm records（13 条补丁，顺序固定）。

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
           'android10-exception-probe', 'lan-state-party-signals']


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
        self.assertEqual(len(d), 13)
        self.assertEqual(set(d[0]), {'id', 'reason', 'source', 'before_sha256',
                                      'after_sha256', 'before_chars', 'after_chars'})
        self.assertEqual(d[0]['id'], PATCH['id'])
        self.assertEqual(d[0]['before_sha256'], hashlib.sha256(BEFORE.encode()).hexdigest())
        self.assertEqual(d[0]['after_sha256'], hashlib.sha256(AFTER.encode()).hexdigest())
        blob = json.dumps(d, ensure_ascii=False)
        self.assertNotIn(BEFORE, blob)
        self.assertNotIn(AFTER, blob)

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
        self.assertIn('const records=new Map();', AFTER)
        self.assertIn('globalThis.labSaveEquipment', AFTER)
        self.assertIn('wzm-1797-equipment-v1', AFTER)
        self.assertIn('wzm-310-equipment-v2', AFTER)  # 仅一次性迁移旧档
        self.assertNotIn('setPath', AFTER)
        self.assertNotIn('MAX_LEAVES', AFTER)

    @needs_baseline
    def test_other_patches_still_present(self):
        patched = HP.apply(BASE)
        self.assertEqual(patched.count('globalThis.labPushN=0;globalThis.labWaitN=0;globalThis.labErrN=0;'), 2)
        self.assertIn("globalThis.labVmPtr=null;globalThis.labVmSeen='';", patched)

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
