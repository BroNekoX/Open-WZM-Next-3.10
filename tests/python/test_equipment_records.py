# -*- coding: utf-8 -*-
"""otherwzm records 配装存储（boot_equip.lua）的行为回归。

直接运行 Lupa 的伪 userdata：每次新 VM 全量重放、严格 get 比较、逐次 set 入队。
"""
import json
import os
import shutil
import subprocess
import sys
import unittest

import lupa

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import clean_base as C  # noqa: E402

BLOCK_START = "Lab.once('equip-store', function()\n"


def load_block():
    src = C.boot_source()
    start = src.index(BLOCK_START)
    end = src.index("\nend)", start) + len("\nend)")
    return src[start:end]


PRELUDE = r"""
Lab = { once = function(key, fn) return fn() end }
CoD = { StatsGroup = { NonGame=2, PrivateLoadouts=4, WZPrivateLoadouts=5,
                       RankedLoadouts=3, WZRankedLoadouts=6 } }
ProjectWZMLocalCustomization = {}
LOADOUT = { GetLoadoutStatsGroup = function() return 3 end }
local world = {}
local dataOf = setmetatable({}, { __mode = 'k' })
local sharedMt = {}
local function rootFor(g, m)
 local k = tostring(g) .. '|' .. tostring(m)
 local r = world[k]
 if not r then r = { kids = {} } world[k] = r end
 return r
end
local function mkNode(d)
 local u = d.u
 if u then return u end
 u = io.tmpfile() u:close()
 d.u = u dataOf[u] = d debug.setmetatable(u, sharedMt)
 return u
end
sharedMt.__index = function(self, key)
 local d = dataOf[self]
 if key == 'set' then
  return function(_, v) if d.reject then return false end d.v = v return true end
 end
 if key == 'get' then return function() return d.v end end
 local kid = d.kids[key]
 if not kid then kid = { kids = {} } d.kids[key] = kid end
 return mkNode(kid)
end
PLAYER_DATA = { IO = function(c, g, m)
 if c ~= 0 then return nil end
 return mkNode(rootFor(g, m))
end }
local function at(g, m, path)
 local d = rootFor(g, m)
 for i = 1, #path do
  local k = path[i] local kid = d.kids[k]
  if not kid then kid = { kids = {} } d.kids[k] = kid end
  d = kid
 end
 return d
end
function __get(g, m, path) return at(g, m, path).v end
function __set(g, m, path, v) at(g, m, path).v = v end
function __reject(g, m, path, on) at(g, m, path).reject = on end
function __drain() return ProjectWZMLocalCustomization.persistence.drain() end
function __stats()
 local s = ProjectWZMLocalCustomization.persistence
 return string.format('%d;%d', s.restored, s.failed)
end
"""


class EquipmentRecordsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.block = load_block()

    def new_vm(self, saved=None, applied=True, before=''):
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute(PRELUDE)
        if before:
            L.execute(before)
        if saved is not None:
            L.execute(saved)
        else:
            L.execute('rawset(_G,"ProjectWZMSavedEquipment",{})')
        if applied:
            L.globals().ProjectWZMEquipApplied = True
        L.execute(self.block)
        return L

    @staticmethod
    def drain(L):
        raw = L.eval('__drain()')
        if raw is None:
            return None
        assert isinstance(raw, str) and raw.startswith('equipment-save:'), raw
        return json.loads(raw[len('equipment-save:'):])

    def test_every_new_vm_replays_records_even_if_applied_marker_set(self):
        saved = ("rawset(_G,'ProjectWZMSavedEquipment',{{group=4,mode=1,"
                 "path={'a'},value='x'}})")
        # ProjectWZMEquipApplied 是 Next v3 的跨 VM 跳过标志；otherwzm 不认它。
        L = self.new_vm(saved, applied=True)
        self.assertEqual(L.eval("__get(4,1,{'a'})"), 'x')
        self.assertEqual(L.eval('__stats()'), '1;0')
        self.assertIsNone(self.drain(L), '恢复期间不能重新入队')

    def test_failed_readback_counts_failed(self):
        saved = ("rawset(_G,'ProjectWZMSavedEquipment',{{group=4,mode=1,"
                 "path={'a'},value='x'}})")
        L = self.new_vm(saved, before="__reject(4,1,{'a'},true)")
        self.assertEqual(L.eval('__stats()'), '0;1')

    def test_string_value_is_written_even_when_engine_number_stringifies_same(self):
        # v3 的 tostring 比较会把存档 "1072" 与引擎数字 1072 当成相等而跳过。
        saved = ("rawset(_G,'ProjectWZMSavedEquipment',{{group=4,mode=1,"
                 "path={'a'},value='1072'}})")
        L = self.new_vm(saved, before="__set(4,1,{'a'},1072)")
        self.assertEqual(L.eval("__get(4,1,{'a'})"), '1072')
        self.assertEqual(L.eval("type(__get(4,1,{'a'}))"), 'string')

    def test_set_records_new_value_path_and_type(self):
        L = self.new_vm()
        L.execute("local r=PLAYER_DATA.IO(0,4,1) r.slots[0].weapon:set('x')")
        ops = self.drain(L)
        self.assertEqual(ops, [{'group':4,'mode':1,'path':['slots',0,'weapon'],'value':'x'}])
        self.assertIsNone(self.drain(L))
        L.execute("local r=PLAYER_DATA.IO(0,4,1) r.a:set(1072)")
        ops = self.drain(L)
        self.assertIsInstance(ops[0]['value'], int)
        self.assertEqual(ops[0]['value'], 1072)

    def test_record_preserves_new_value_type(self):
        L = self.new_vm()
        L.execute("local r=PLAYER_DATA.IO(0,4,1) r.a:set('1072')")
        self.assertEqual(self.drain(L)[0]['value'], '1072')
        L.execute("local r=PLAYER_DATA.IO(0,4,1) r.a:set(1072)")
        self.assertEqual(self.drain(L)[0]['value'], 1072)
        L.execute("local r=PLAYER_DATA.IO(0,4,1) r.a:set(false)")
        self.assertIs(self.drain(L)[0]['value'], False)

    def test_nongame_filter_is_still_the_latest_four(self):
        L = self.new_vm()
        L.execute("local r=PLAYER_DATA.IO(0,2) r.squadMembers.killstreakSetups[0]:set('uav')")
        self.assertIsNone(self.drain(L), 'killstreak 不属于四类白名单')
        L.execute("local r=PLAYER_DATA.IO(0,2) r.operatorSkins[0]:set('x')")
        self.assertEqual(self.drain(L)[0]['path'], ['operatorSkins', 0])

    def test_otherwzm_removed_reapply_flush_and_stats_tree(self):
        src = ''.join((C.boot_source(),))
        for gone in ('ProjectWZMReapplyEquipment', 'ProjectWZMEquipFlush', '__labEquipReapplyAt',
                     'savedRow', 'writeLeaf', 'strict_compare'):
            self.assertNotIn(gone, src)
        # 旧版每条 set 直接入队；没有树形已存值缓存。
        self.assertIn("store.pending[#store.pending+1]", src)
        self.assertIn("if node:get()~=op.value then error(\"Equipment restore verification failed\") end", src)

    @unittest.skipUnless(shutil.which('node'), 'needs node')
    def test_js_records_store_and_v2_migration(self):
        path = os.path.join(ROOT, 'tests', 'js', 'equipment_store_test.js')
        r = subprocess.run([shutil.which('node'), path], capture_output=True, text=True, encoding='utf-8')
        self.assertEqual(r.returncode, 0, (r.stdout + r.stderr)[-3000:])
        self.assertIn('OK ', r.stdout)


if __name__ == '__main__':
    unittest.main()
