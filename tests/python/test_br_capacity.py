import json
import sys
from pathlib import Path
import shutil
import subprocess
import unittest
try:
    import lupa
except ImportError:
    lupa = None

ROOT = Path(__file__).resolve().parents[2]


class VerdanskCapacity(unittest.TestCase):
    @unittest.skipUnless(shutil.which('node'), 'node required')
    def test_page_preflight_and_readback(self):
        subprocess.run(['node', str(ROOT / 'tests/js/br_capacity_test.js')], check=True)

    @unittest.skipUnless(lupa and shutil.which('node'), 'needs Node and Lua')
    def test_assembled_settings_to_lobby_and_squad_table(self):
        baseline = ROOT / 'unpacked/harness/baseline.js'
        if not baseline.exists():
            self.skipTest('needs cached baseline')
        sys.path.insert(0, str(ROOT / 'tools'))
        import clean_base as c
        js = c.assemble_harness(baseline.read_bytes().decode('utf8'), c.boot_source(),
                                c.page_source(), c.gfx_extra())['js']
        out = subprocess.run(['node', str(ROOT / 'tests/js/br_capacity_test.js'), '--assembled'],
                             input=js.encode(), stdout=subprocess.PIPE, check=True)
        sources = json.loads(out.stdout)
        self.assertEqual(len(sources), 4)
        for total, source in zip((32, 48, 64, 96), sources):
            vm = lupa.LuaRuntime()
            self.assertEqual(vm.execute(source), 'ready')
            self.assertEqual(vm.globals().ProjectWZMSavedSettings.counts.mp_mgl_verdansk, total)
            self.assertEqual(vm.globals().ProjectWZMSavedSettings.difficulty, 1)
            self.assertEqual(vm.globals().ProjectWZMSavedSettings.brDifficulty, 3)
            self.assertIs(vm.globals().ProjectWZMVerdanskPool, True if total > 32 else None)

    @unittest.skipUnless(lupa, 'lupa required')
    def test_presets_require_pool_and_count_real_members_once(self):
        match = (ROOT / 'src/lua/boot_match.lua').read_text('utf8')
        page = (ROOT / 'src/lua/boot_page.lua').read_text('utf8')
        tables = page[page.index("rawset(_G,'ProjectWZMBRBots'"):page.index("rawset(_G,'ProjectWZMBRResurgence'")]
        plan = match[match.index('  local lobby=(rawget'):match.index('  state.playerCount=total')+len('  state.playerCount=total')]
        assign = page[page.index('local function assignBrBots'):page.index("rawset(_G,'ProjectWZMBrAssign'")]
        lua = lupa.LuaRuntime()
        counts = page[page.index('local defaultBRCounts='):page.index('local function isMP()', page.index('local defaultBRCounts='))]
        lua.execute(tables + "local lab={selectedMap='mp_mgl_verdansk'}\n" + counts + '''
local hint,ffa,limit
local function showBrHint(text)hint=text end
local dummy=function() end
Lobby={BotTeams={Friendly=1,Enemy=2,FFA=3}}; Dvar={}
local function n(obj,hash)
 if obj==Dvar then return function(_,v)limit=v end end
 if hash=='e91bda4a0c29fab' then return function(k,v) if k==3 then ffa=v end end end
 return dummy
end
local state={map='mp_mgl_verdansk',squadSize=2}
''' + assign + '''
local function choose(n,lanMembers,pool)
 ProjectWZMVerdanskPool=pool;hint=nil;state.playerCount=nil
 local selection=lab;lab.brCounts[lab.selectedMap]=n
''' + plan + '''
 assignBrBots(state.playerCount)
end
for _,n in ipairs({32,48,64,96}) do
 for _,humans in ipairs({1,2,4}) do
  choose(n,humans,true)
  assert(not hint and state.playerCount==n and limit==n and ffa==n-humans)
 end
end
choose(32,1,nil);assert(not hint and ffa==31)
choose(96,1,nil);assert(hint and not state.playerCount)
choose(96,1,false);assert(hint and not state.playerCount)
choose(127,1,true);assert(not hint and ffa==31 and limit==32)
state.map='mp_mgl_escape4';lab.selectedMap=state.map
choose(64,1,nil);assert(not hint and limit==48 and ffa==47)
choose(32,2,nil);assert(not hint and limit==32 and ffa==30)
''')
