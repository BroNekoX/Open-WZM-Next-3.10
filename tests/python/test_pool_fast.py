# -*- coding: utf-8 -*-
"""字符串池位图分配器块（src/js/pool_fast.js）的离线契约测试。

    python tests/python/test_pool_fast.py
    python -m unittest discover -s tests/python -p 'test_*.py'

五层：
  1) Config 契约：C 的 Config 字段顺序与基线逐字段一致，JS 的 CO 偏移由 C 文本重算核对，
     三个入口地址/prologue 与基线一致；
  2) 装载契约：守卫、二次替换（replaceFast 的是入口 stub，不是 pool_alloc）、惰性建图的
     标志与重置点、mmap 自检、失败即不安装、配置默认值、对外形状；
  3) 行为（有 node 时）：把块放进真实 JS 引擎跑一遍，验证没有紧凑池时什么都不动；
  4) 行为（有 node 时）：mock 出 Frida 的最小表面跑安装路径 —— 状态机、入口 stub 的指令流、
     二次替换失败时的回滚顺序（文本断言抓不到安装路径里的拼写错误，这一层抓）；
  5) 行为（有 clang + node 时）：把内嵌 C 编成 wasm32 真跑 pool_selftest（含 external text）
     与「位图被整张清掉」的重建路径。

不装包、不碰设备；3/4/5 的依赖不在时 skip，不影响其余断言。
"""
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
JS = os.path.join(ROOT, 'src', 'js', 'pool_fast.js')
BASELINE = os.path.join(ROOT, 'unpacked', 'harness', 'baseline.js')

# 基线里紧凑池那一段的句柄（只读参考，不许改）。
BASE_STRUCT = 'typedef struct { B *base; B *meta;'

FIELD = re.compile(r'^([A-Za-z_][A-Za-z0-9_]*)\s*(\**)\s*([A-Za-z_][A-Za-z0-9_]*)$')
SCALAR = {'B': (1, 1), 'U': (4, 4), 'UP': (8, 8)}


def read_text(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


def code_only(text):
    '''去掉 /* ... */ 注释：断言「代码里没有 X」时不能让注释里的 X 命中。'''
    return re.sub(r'/\*.*?\*/', '', text, flags=re.S)


def embedded_c(src):
    '''C 正文只认 src/native/cmodule/pool_fast.c（JS 里只剩 C 占位标记）。'''
    assert '/*__C_INCLUDE__:pool_fast.c__*/' in src, 'JS 里没有 C 占位标记'
    with open(os.path.join(ROOT, 'src', 'native', 'cmodule', 'pool_fast.c'),
              encoding='utf-8', newline='') as f:
        return f.read()


def config_fields(text):
    '''从 C 文本里按顺序取 (名字, 基类型, 星号)。'''
    a = text.index(BASE_STRUCT)
    body = text[text.index('{', a) + 1:text.index('} Config;', a)]
    out = []
    for part in body.split(';'):
        part = part.strip()
        if not part:
            continue
        m = FIELD.match(part)
        if not m:
            raise AssertionError('没法解析的 Config 字段: ' + part)
        out.append(m.groups())
    return out


def config_offsets(fields):
    '''LP64 偏移（arm64：指针 8、unsigned long 8、unsigned int 4）。

    fields 是 (基类型, 星号, 名字)；偏移契约就是基线 allocate 时算出来的那些数。
    '''
    off = 0
    got = {}
    for base, stars, name in fields:
        if stars:
            size = align = 8
        else:
            size, align = SCALAR[base]
        off = (off + align - 1) // align * align
        got[name] = off
        off += size
    return got, (off + 7) // 8 * 8


def entry_pairs(text, name):
    '''取 `const <name>=[[off,word],...];` 里的 (offset, prologue) 表。'''
    m = re.search(r'const ' + name + r'=\[(\[.*?\])\];', text, re.S)
    if not m:
        raise AssertionError(name + ' 表没找到')
    return [(int(a, 16), int(b, 16)) for a, b in
            re.findall(r'\[(0x[0-9a-f]+),(0x[0-9a-f]+)\]', m.group(1))]


def js_object(src, name):
    m = re.search(r'const ' + name + r'=\{([^}]*)\};', src, re.S)
    if not m:
        raise AssertionError('JS 对象没找到: ' + name)
    return {k: int(v, 0) for k, v in re.findall(r'([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(0x[0-9a-fA-F]+|\d+)', m.group(1))}


class ConfigContract(unittest.TestCase):
    '''数据结构与地址：与基线逐字段一致，偏移由 C 文本重算。'''

    def test_c_struct_matches_baseline(self):
        c = embedded_c(read_text(JS))
        base = read_text(BASELINE)
        self.assertEqual(config_fields(c), config_fields(base),
                         'Config 字段顺序/类型必须与基线 1737 行逐字段一致')

    def test_js_offsets_match_c(self):
        src = read_text(JS)
        c = embedded_c(src)
        fields = config_fields(c)
        off, total = config_offsets(fields)
        self.assertEqual(total, 112)
        self.assertLessEqual(total, 128, '基线只 Memory.alloc(128) 一个 Config')
        co = js_object(src, 'CO')
        self.assertEqual(sorted(co), sorted(off), 'CO 必须覆盖 Config 的每个字段')
        for name, want in off.items():
            self.assertEqual(co[name], want, name + ' 偏移')
        # 基线自己的读取点也要对得上：external_bytes 96 / external_enable 104 / threshold 108。
        self.assertEqual(co['external_bytes'], 96)
        self.assertEqual(co['external_enable'], 104)
        self.assertEqual(co['string_caller'], 64)
        self.assertEqual(co['used'], 44)

    def test_entry_addresses_match_baseline(self):
        src = read_text(JS)
        base = read_text(BASELINE)
        mine = entry_pairs(src, 'ENTRY')
        self.assertEqual(mine, [(0x259afc4, 0xd10183ff), (0x259b634, 0xd10143ff), (0x259ba18, 0xd101c3ff)])
        self.assertEqual(mine, entry_pairs(base, 'expected'),
                         '三处入口与基线 1975 行必须同址同 prologue')

    def test_bitmap_geometry(self):
        src = read_text(JS)
        c = embedded_c(src)
        self.assertIn('#define N 524288U', c)
        self.assertIn('#define W (N / 64U)', c)
        self.assertIn('const N=524288;', src)
        self.assertIn('const W=8192;', src)
        self.assertEqual(8192, 524288 // 64)
        self.assertIn('RT.bits=Memory.alloc(N/8);', src)


class LoadContract(unittest.TestCase):
    '''装载那一层：守卫、二次替换、惰性建图、自检、配置、对外形状。'''

    def setUp(self):
        self.src = read_text(JS)
        self.c = embedded_c(self.src)

    def test_guard_is_first_and_does_no_work(self):
        code = code_only(self.src)
        # 块内容每一拍都会跑：守卫之前只允许注释（去掉注释后必须是文件开头）。
        self.assertTrue(code.strip().startswith('if(!globalThis.labPoolFastArmed){'), code[:80])
        self.assertIn('globalThis.labPoolFastArmed=1;', code)
        self.assertEqual(code.count('setTimeout('), 1, '只在定时器线程装一次')
        self.assertNotIn('setInterval', code, '装完之后不轮询')
        self.assertNotIn('Interceptor.attach', code, '本块只替换池入口，不 attach')

    def test_entries_are_patched_not_replaced(self):
        '''引擎入口已经被基线 replaceFast 过，Frida 不允许二次替换（真机实测
        "already replaced this function"）；所以改基线 CModule 的三个函数头。'''
        self.assertNotRegex(self.src, r'Interceptor\.replaceFast\s*\(', '不再调用二次替换')
        self.assertNotIn('Interceptor.replaceFast(base.add(off),rep);', self.src)
        self.assertIn("const plan=[[cm.pool_alloc,RT.cm.pool_alloc,'alloc']", self.src)
        self.assertIn('Memory.patchCode(entry,32,code=>{', self.src)
        self.assertIn("w.putLdrRegAddress('x16',dest);", self.src)
        self.assertIn("w.putBrReg('x16');", self.src)
        self.assertIn("skipped('no-pool-functions')", self.src)
        # 失败路径：按改之前的 32 字节写回，log 一次 unavailable，不重试。
        self.assertIn('const saved=entry.readByteArray(32);', self.src)
        self.assertIn('c.writeByteArray(buf)', self.src)
        self.assertIn("S.state='unavailable';", self.src)
        self.assertIn("log(L,{state:'unavailable',at:failed.name", self.src)
        self.assertIn('if(!undo)drop();', self.src)
        for tok in ("skipped('no-compact-pool')", "skipped('no-libgame')",
                    "skipped('no-libc')", "skipped('no-native-api')"):
            self.assertIn(tok, self.src, tok)
        # 入口的前 4 字节已经是基线的跳转，原始 prologue 只能记录、不能当门槛。
        self.assertNotIn("skipped('prologue:", self.src)
        self.assertIn('const prologue=ENTRY.map(', self.src)

    def test_lazy_bitmap_rebuild(self):
        # 自检 Config 必须另开一块（C 读的是 *pool_cfg）：把字段写进 8 字节的指针单元会写穿堆。
        self.assertIn('RT.cell=Memory.alloc(8);', self.src)
        self.assertIn('RT.tcfg=Memory.alloc(128);', self.src)
        self.assertIn('RT.cell.writePointer(RT.tcfg);', self.src)
        for f in ('base', 'meta', 'lengths', 'counter', 'mutex', 'origins', 'texts'):
            self.assertIn('RT.tcfg.add(CO.%s).writePointer(' % f, self.src)
            self.assertNotIn('RT.cell.add(CO.%s)' % f, self.src)
        # CModule 数据段只读：ready 标志不能是 static 变量，必须是 JS 传的 cell（真机实测过写它会崩）。
        self.assertNotIn('static volatile int pool_ready', self.c)
        self.assertIn('#define pool_ready (pool_stat[5])', self.c)
        self.assertIn('void pool_reset_ready(void) { pool_ready = 0; }', self.c)
        self.assertIn('static void ensure(void) { if (!pool_ready || cfg.used == 0) pool_rebuild(); }', self.c)
        self.assertEqual(self.c.count('pool_ready = 1;'), 1, 'pool_rebuild 是唯一的建图点')
        self.assertEqual(self.c.count('ensure();'), 3, '三个入口都在锁内 ensure')
        # 每次重建都在持锁之后（三个入口都是 lock 之后马上 ensure）。
        for entry in ('void *pool_alloc(', 'void pool_free(', 'void *pool_resize('):
            body = self.c[self.c.index(entry):]
            self.assertLess(body.index('lock(cfg.mutex)'), body.index('ensure();'), entry)
        # JS 侧顺序：自检 -> munmap -> 指回真 Config -> 清统计/清标志 -> 改函数头。
        order = ['const self=new NativeFunction(RT.cm.pool_selftest',
                 'munmap(arena,size)',
                 'RT.cell.writePointer(pool.cfg)',
                 'new NativeFunction(RT.cm.pool_reset_ready',
                 'const cm=pool.cm;',
                 'const plan=']
        at = [self.src.index(tok) for tok in order]
        self.assertEqual(at, sorted(at), '装载顺序被改了')
        self.assertIn('if(self!==0){S.state=\'selftest:\'+self;', self.src)
        self.assertIn('if (!pool_ready || cfg.used == 0)', self.c)  # 重置后整张失步也重建

    def test_selftest_runs_on_mmap_then_unmaps(self):
        self.assertIn('const arena=mmap(ptr(0),size,3,0x22,-1,0);', self.src)
        self.assertIn("const mmap=new NativeFunction(sym('mmap')", self.src)
        self.assertIn("const munmap=new NativeFunction(sym('munmap')", self.src)
        self.assertIn('if(arena.equals(ptr(\'0xffffffffffffffff\')))throw Error(\'selftest mmap failed\');', self.src)
        sizes = re.findall(r'take\((0x[0-9a-f]+|N\*\d+|\d+)\)', self.src)
        self.assertEqual(sizes[:5], ['0xd00000', '0x80000', 'N*4', 'N*8', 'N*8'])
        self.assertIn('const mapSize=0xd00000+0x80000+N*4+N*8+N*8+8+64;', self.src)
        # 自检数组必须在替换之前还回去。
        self.assertLess(self.src.index('munmap(arena,size)'), self.src.index('const plan='))

    def test_bitmap_is_js_memory_not_cmodule_data(self):
        self.assertIn('extern UP pool_bits[];', self.c)
        self.assertNotRegex(self.c, r'^\s*(static\s+)?UP\s+pool_bits\s*\[', '位图不能定义在 CModule 数据段')
        self.assertNotRegex(self.c, r'^\s*(static\s+)?U\s+pool_stat\s*\[', '统计单元同样由 JS 传')
        self.assertIn('extern U pool_stat[];', self.c)
        self.assertIn('pool_bits:RT.bits', self.src)
        self.assertIn('pool_stat:RT.stat', self.src)
        self.assertIn('pool_cfg:RT.cell', self.src)

    def test_libc_only_no_glib(self):
        for bad in ('g_malloc', 'g_free', '#include', 'gum_'):
            self.assertNotIn(bad, self.c, bad)
        for sym in ("'pthread_mutex_lock'", "'pthread_mutex_unlock'", "'memset'",
                    "'memcpy'", "'malloc'", "'free'"):
            self.assertIn('sym(' + sym + ')', self.src, sym)
        for decl in ('extern int lock(void *);', 'extern int unlock(void *);',
                     'extern void *memset(void *, int, UP);', 'extern void *memcpy(void *, const void *, UP);',
                     'extern void *malloc(UP);', 'extern void free(void *);', 'extern void failure(U, U, U);'):
            self.assertIn(decl, self.c, decl)

    def test_config_key_and_default(self):
        self.assertIn("MEDIA+'labGpu.json'", self.src)
        self.assertIn("raw=(cf.pool===undefined||cf.pool===null)?'1':String(cf.pool);", self.src)
        self.assertIn("if(raw==='0')", self.src)
        # 读盘只在这一个 setTimeout 里，装完不再读。
        self.assertEqual(self.src.count('File.readAllText'), 1)

    def test_external_text_is_kept_and_tested(self):
        for tok in ('static void free_text(U i)', 'static int make_text(U i, U bytes)',
                    'void *translate(void *p)', 'cfg.external_bytes', 'cfg.external_count',
                    'cfg.external_enable', 'cfg.external_threshold'):
            self.assertIn(tok, self.c, tok)
        for code in (10, 11, 12, 13, 14):
            self.assertIn('return %d;' % code, self.c, 'external text 自检码 %d' % code)
        self.assertIn('cfg.external_threshold = 0;', self.c)

    def test_public_shape(self):
        for tok in ('globalThis.labPoolFast=S;', "const S={state:'pending',err:''};", 'S.stats=function(){'):
            self.assertIn(tok, self.src, tok)
        for key in ('allocs', 'frees', 'resizes', 'stale', 'rebuilds', 'used', 'failures',
                    'externalCount', 'externalBytes'):
            self.assertIn(key + ':', self.src, key)
        # 状态词表就是注释里写的那几个。
        for state in ("'pending'", "'off'", "'unavailable'", "'installed'", "'failed'"):
            self.assertIn(state, self.src, state)
        # 安装后只 log 一次摘要。
        self.assertEqual(self.src.count("log(L,{state:'installed'"), 1)


NODE_SKIP_PROBE = r'''
const fs = require('fs'), vm = require('vm');
const src = fs.readFileSync(process.argv[2], 'utf8');
function run(extra) {
  const sandbox = Object.assign({log: function(){}, setTimeout: setTimeout}, extra || {});
  const ctx = vm.createContext(sandbox);
  vm.runInContext(src, ctx, {filename: 'pool_fast.js'});
  return new Promise(res => setTimeout(() => res(ctx), 50));
}
(async () => {
  const a = await run();
  const b = await run({Process: {findModuleByName: () => null},
                       labCompactPoolState: {cfg: {}, mutex: 1, failure: 1}});
  process.stdout.write(JSON.stringify({
    a: {state: a.labPoolFast.state, err: a.labPoolFast.err,
        keys: Object.keys(a.labPoolFast).sort(), stats: typeof a.labPoolFast.stats},
    b: {state: b.labPoolFast.state, err: b.labPoolFast.err},
  }));
})();
'''


@unittest.skipUnless(shutil.which('node'), 'needs node')
class LoadBehaviour(unittest.TestCase):
    '''把块放进真实 JS 引擎：没有紧凑池 / 没有 libgame 时什么都不动。'''

    def test_guard_and_preconditions(self):
        with tempfile.TemporaryDirectory() as td:
            probe = os.path.join(td, 'probe.js')
            with open(probe, 'w', encoding='utf-8', newline='\n') as f:
                f.write(NODE_SKIP_PROBE)
            r = subprocess.run([shutil.which('node'), probe, JS], capture_output=True,
                               text=True, encoding='utf-8')
        self.assertEqual(r.returncode, 0, r.stderr[-2000:])
        got = json.loads(r.stdout)
        self.assertEqual(got['a']['state'], 'skipped')
        self.assertEqual(got['a']['err'], 'no-compact-pool')
        self.assertEqual(got['a']['keys'], ['err', 'state', 'stats'])
        self.assertEqual(got['a']['stats'], 'function')
        self.assertEqual(got['b']['state'], 'skipped')
        self.assertEqual(got['b']['err'], 'no-libgame')


# 离线自检的宿主 shim：给内嵌 C 的 extern 提供定义。wasm32 上 long 只有 32 位，
# 所以测试副本把 UP 换成 unsigned long long（arm64 上两者都是 64 位，语义完全一样）。
SHIM_C = r'''
typedef unsigned int U;
typedef unsigned long long UP;
typedef unsigned char B;
typedef struct { B *base; B *meta; U *lengths; U *counter; void *mutex; U next; U used; U allocations; U failures; U bad_frees; void *string_caller; U compact_allocations; UP *origins; B **texts; U external_bytes; U external_count; U external_enable; U external_threshold; } Config;
#define N 524288U
#define W (N / 64U)
static B base_[0xd00000];
static B meta_[N];
static U lens_[N];
static UP orig_[N];
static B *texts_[N];
static U ctr_[2];
static long long mtx_[8];
static Config cfg_mem;
Config *pool_cfg;
UP pool_bits[W];
U pool_stat[16];
U pool_selftest(void);
void pool_reset_ready(void);
void *pool_alloc(U, U, void *);
void pool_free(void *);
static B heap_[4u << 20];
static U heap_at;
static U fail_count;
void *memset(void *p, int c, UP n) { B *b = (B *)p; while (n--) *b++ = (B)c; return p; }
void *memcpy(void *d, const void *s, UP n) { B *a = (B *)d; const B *b = (const B *)s; while (n--) *a++ = *b++; return d; }
void *malloc(UP n) { void *p; n = (n + 15ULL) & ~15ULL; if (heap_at + n > sizeof(heap_)) return 0; p = heap_ + heap_at; heap_at += (U)n; return p; }
void free(void *p) { (void)p; }
int lock(void *m) { (void)m; return 0; }
int unlock(void *m) { (void)m; return 0; }
void failure(U a, U b, U c) { (void)a; (void)b; (void)c; fail_count++; }
int run(void) {
    cfg_mem.base = base_; cfg_mem.meta = meta_; cfg_mem.lengths = lens_; cfg_mem.counter = ctr_;
    cfg_mem.mutex = mtx_; cfg_mem.origins = orig_; cfg_mem.texts = texts_;
    cfg_mem.external_enable = 0; cfg_mem.external_threshold = 0;
    pool_cfg = &cfg_mem;
    pool_reset_ready();
    return (int)pool_selftest();
}
int stale_probe(void) {
    U i; void *p;
    for (i = 0; i < W; i++) pool_bits[i] = 0;
    p = pool_alloc(24, 0, 0);
    if (!p) return 1;
    pool_free(p);
    return 0;
}
int fails(void) { return (int)fail_count; }
int heap_used(void) { return (int)heap_at; }
'''

WASM_RUNNER = r'''
const fs = require('fs');
WebAssembly.instantiate(fs.readFileSync(process.argv[2]), {}).then(r => {
  const e = r.instance.exports;
  process.stdout.write(JSON.stringify(
    {selftest: e.run(), stale: e.stale_probe(), fails: e.fails(), heap: e.heap_used()}));
}).catch(e => { process.stdout.write(JSON.stringify({error: String(e)})); });
'''


def find_clang():
    '''找本机 clang（PATH 或 Android NDK）。找不到就 skip 那一层。'''
    exe = 'clang.exe' if os.name == 'nt' else 'clang'
    found = shutil.which('clang')
    if found:
        return found
    roots = []
    local = os.environ.get('LOCALAPPDATA')
    if local:
        roots.append(os.path.join(local, 'Android', 'Sdk', 'ndk'))
    roots += [os.path.expanduser('~/Android/Sdk/ndk'),
              os.path.expanduser('~/Library/Android/sdk/ndk'),
              os.path.expanduser('~/android-sdk/ndk'),
              '/opt/android-sdk/ndk']
    for ndk in roots:
        if not os.path.isdir(ndk):
            continue
        for ver in sorted(os.listdir(ndk), reverse=True):
            for pre in ('windows-x86_64', 'linux-x86_64', 'darwin-x86_64'):
                cand = os.path.join(ndk, ver, 'toolchains', 'llvm', 'prebuilt', pre, 'bin', exe)
                if os.path.exists(cand):
                    return cand
    return None


CLANG = find_clang()
NODE = shutil.which('node')

# mock 版安装探针的正文（下面 InstallBehaviour 用）。
INSTALL_PROBE = r'''// mock 出 Frida 的最小表面，把安装路径真跑一遍：抓 ReferenceError/拼写错误，
// 并核对 entry stub 的指令流、二次替换失败时的回滚顺序。
const fs = require('fs'), vm = require('vm');
const src = fs.readFileSync(process.argv[2], 'utf8');
const BASE = 0x100000;
const PROLOGUE = [[0x259afc4, 0xd10183ff], [0x259b634, 0xd10143ff], [0x259ba18, 0xd101c3ff]];
const LIBC = ['pthread_mutex_lock', 'pthread_mutex_unlock', 'memset', 'memcpy', 'malloc', 'free', 'mmap', 'munmap'];

function scenario(poolCfg, failOn) {
  const store = {ptr: {}, u32: {}, bytes: {}};
  for (const [off, word] of PROLOGUE) store.u32[BASE + off] = word;
  let next = 0x30000000;
  const words = [], events = [], patched = [], restored = [], reads = [], protects = [];
  let patchCalls = 0;
  function P(addr) { this.addr = addr; }
  P.prototype.add = function (n) { return new P(this.addr + n); };
  P.prototype.toString = function () { return '0x' + this.addr.toString(16); };
  P.prototype.equals = function (o) { return !!o && this.addr === o.addr; };
  P.prototype.readU32 = function () { return store.u32[this.addr] || 0; };
  P.prototype.readByteArray = function (n) { reads.push(this.addr); return new ArrayBuffer(n); };
  P.prototype.writePointer = function (p) { store.ptr[this.addr] = p.addr; };
  P.prototype.writeByteArray = function (a) { store.bytes[this.addr] = a.length; };
  function ptr(v) { return new P(typeof v === 'string' ? Number(BigInt(v)) : Number(v)); }
  const LA = {}; LIBC.forEach((n, i) => { LA[n] = 0x7000 + i; });
  const NF = {};
  function NativeFunction(addr) { const a = addr.addr; return function () { return NF[a] ? NF[a]() : 0; }; }
  function CModule() {
    this.pool_alloc = new P(0x90000); this.pool_free = new P(0x90001); this.pool_resize = new P(0x90002);
    this.pool_selftest = new P(0x90003); this.pool_reset_ready = new P(0x90004);
    NF[0x90003] = () => 0; NF[0x90004] = () => 0;
  }
  function Arm64Writer() {}
  Arm64Writer.prototype.putInstruction = function (w) { words.push(w >>> 0); };
  Arm64Writer.prototype.putLdrRegAddress = function (r, a) { words.push('ldr ' + r + ' ' + a.addr); };
  Arm64Writer.prototype.putBrReg = function (r) { words.push('br ' + r); };
  Arm64Writer.prototype.flush = function () { return true; };
  NF[LA.mmap] = () => new P(0x50000000); NF[LA.munmap] = () => 0;
  const libc = {getExportByName: n => new P(LA[n])};
  const sandbox = {
    log: (ev, d) => events.push(ev + ':' + (d && d.state)), setTimeout: setTimeout, ptr: ptr,
    Process: {pageSize: 4096,
              findModuleByName: n => (n === 'libgame.so' ? {base: new P(BASE)} : (n === 'libc.so' ? libc : null))},
    Memory: {alloc: n => { const p = new P(next); next += Math.max(n, 8); return p; },
             protect: (p, n, prot) => { protects.push([p.addr, prot]); return true; },
             patchCode: (p, n, fn) => {
               patchCalls++;
               if (failOn === patchCalls) throw new Error('patchCode unavailable');
               let wrote = false;
               fn({writeByteArray: function () { wrote = true; restored.push(p.addr); },
                   writeU32: function () {}, putInstruction: function () {}});
               if (!wrote) patched.push(p.addr); }},
    CModule: CModule, Arm64Writer: Arm64Writer, NativeFunction: NativeFunction,
    File: {readAllText: () => '{"pool":"' + poolCfg + '"}'},
    labCompactPoolState: {cfg: new P(0x40000000), mutex: new P(0x40000100), failure: 1,
                          cm: new CModule()},
  };
  const ctx = vm.createContext(sandbox);
  vm.runInContext(src, ctx, {filename: 'pool_fast.js'});
  return new Promise(res => setTimeout(() => res({
    state: ctx.labPoolFast.state, err: ctx.labPoolFast.err, events: events,
    patched: patched, restored: restored, reads: reads, words: words, protects: protects,
  }), 60));
}

(async () => {
  process.stdout.write(JSON.stringify({
    installed: await scenario('1', 0),      // 正常装
    unavailable: await scenario('1', 2),    // 第二次 replaceFast 抛异常 -> 回滚第一个
    first: await scenario('1', 1),          // 第一次就抛 -> 什么都没换
    off: await scenario('0', 0),            // 配置 0 -> 什么都不做
    base: BASE,
  }));
})();
'''


@unittest.skipUnless(CLANG and NODE, 'needs clang (wasm32) and node')
class CBehaviour(unittest.TestCase):
    '''把内嵌 C 真编真跑：pool_selftest 必须 0，位图整张清掉后必须能重建。'''

    def test_selftest_and_stale_rebuild(self):
        src = read_text(JS)
        c = embedded_c(src)
        # 只换宽度：wasm32 的 long 是 32 位，UP 必须是 64 位（arm64 上本来就是）。
        c = c.replace('typedef unsigned long UP;', 'typedef unsigned long long UP;')
        c = re.sub(r'(?<=[0-9a-fA-F])UL\b', 'ULL', c)
        self.assertIn('typedef unsigned long long UP;', c)
        with tempfile.TemporaryDirectory() as td:
            for name, text in (('pool_host.c', c), ('shim.c', SHIM_C), ('run.js', WASM_RUNNER)):
                with open(os.path.join(td, name), 'w', encoding='utf-8', newline='\n') as f:
                    f.write(text)
            wasm = os.path.join(td, 'pool.wasm')
            build = subprocess.run([CLANG, '--target=wasm32', '-O2', '-nostdlib',
                                    '-ffreestanding', '-fno-builtin', '-Wl,--no-entry',
                                    '-Wl,--export=run', '-Wl,--export=stale_probe',
                                    '-Wl,--export=fails', '-Wl,--export=heap_used',
                                    '-o', wasm, 'pool_host.c', 'shim.c'],
                                   cwd=td, capture_output=True, text=True, encoding='utf-8')
            self.assertEqual(build.returncode, 0, (build.stdout + build.stderr)[-2000:])
            run = subprocess.run([NODE, os.path.join(td, 'run.js'), wasm], capture_output=True,
                                 text=True, encoding='utf-8')
        self.assertEqual(run.returncode, 0, run.stderr[-2000:])
        got = json.loads(run.stdout)
        self.assertNotIn('error', got, got.get('error'))
        self.assertEqual(got['selftest'], 0, 'pool_selftest 的返回码')
        self.assertEqual(got['stale'], 0, '位图整张失步后 ensure 必须重建（used==0）')
        self.assertEqual(got['fails'], 0, '自检里不该有失败回调')
        self.assertGreater(got['heap'], 0, 'external text 的 malloc 块没被用到')




@unittest.skipUnless(shutil.which('node'), 'needs node')
class InstallBehaviour(unittest.TestCase):
    '''mock 出 Frida 的最小表面，把安装路径真跑一遍。

    这一层抓的是文本断言抓不到的东西：安装路径里的拼写错误（ReferenceError 会被块的
    catch 变成 state='failed'）、三个函数头的跳转指令流、改失败时的字节回滚顺序。
    '''

    def test_install_paths(self):
        with tempfile.TemporaryDirectory() as td:
            probe = os.path.join(td, 'probe.js')
            with open(probe, 'w', encoding='utf-8', newline='\n') as f:
                f.write(INSTALL_PROBE)
            r = subprocess.run([shutil.which('node'), probe, JS], capture_output=True,
                               text=True, encoding='utf-8')
        self.assertEqual(r.returncode, 0, r.stderr[-2000:])
        got = json.loads(r.stdout)
        ok = got['installed']
        self.assertEqual(ok['state'], 'installed', ok['err'])
        # 三个函数头依次被改成 ldr x16,<目标>; br x16（0x90000..2 是 mock 的 CModule 函数）。
        self.assertEqual(ok['patched'], [0x90000, 0x90001, 0x90002])
        self.assertEqual(ok['words'], ['ldr x16 589824', 'br x16', 'ldr x16 589825', 'br x16',
                                       'ldr x16 589826', 'br x16'])
        self.assertEqual(ok['reads'], [0x90000, 0x90001, 0x90002], '改之前先存 32 字节')
        self.assertIn('wzm-pool:installed', ok['events'])
        self.assertNotIn('wzm-pool:failed', ok['events'])
        # 第二次 patchCode 抛异常：把已经改过的第一个按 32 字节写回，log 一次 unavailable。
        half = got['unavailable']
        self.assertEqual(half['state'], 'unavailable')
        self.assertEqual(half['patched'], [0x90000])
        self.assertEqual(half['restored'], [0x90000])
        self.assertIn('wzm-pool:unavailable', half['events'])
        # 第一次就抛：没有半装状态，也就没有可回滚的。
        first = got['first']
        self.assertEqual(first['state'], 'unavailable')
        self.assertEqual(first['patched'], [])
        self.assertEqual(first['restored'], [])
        # 配置 0：一块内存都不分配、一次都不改。
        off = got['off']
        self.assertEqual(off['state'], 'off')
        self.assertEqual(off['patched'], [])
        self.assertEqual(off['protects'], [])


if __name__ == '__main__':
    unittest.main(verbosity=2)
