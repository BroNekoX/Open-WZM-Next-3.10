# -*- coding: utf-8 -*-
"""绘制合并块（src/js/gpu_batch.js，C 源内嵌在 `var CS=` 模板字符串里）的离线契约测试。

    python tests/python/test_gpu_batch.py
    python -m unittest discover -s tests/python -p 'test_*.py'

只做文本 / 结构断言，不跑 JS、不碰设备、不装包。覆盖：
  1) 装载无副作用、单次安装、0x209f6f0 与 vkGetDeviceProcAddr / wrap 逻辑；
  2) multiDrawIndirect 特性偏移 36（VkPhysicalDeviceFeatures 第 36 字节）与 M[13] 关合并的路径；
  3) 默认半速掩码只有 class 1（断言文件里没有把 class 2 默认打开的写法）；
  4) 配置默认值（labGpu.json：gpu_batch / gpu_crumbs / gpu_halfrate）；
  5) bindless 纹理索引 clamp：wantClamp 门控、layout 294 的 descriptorCount、spv_clamp 的
     SPIR-V 修改契约、M[40..44] 与 stats；
  6) C 侧类型、结构、计数器下标、wrapper 生成方式与上游一致。

说明：偏移 36 的检查在 JS 的 vkCreateDevice 回调里（上游同一形状 —— 检测设备特性必须有
vkGetPhysicalDeviceFeatures 的函数指针和 pEnabledFeatures 的写权限，只有 JS 侧拿得到），
C 侧只读 M[2]；所以下面既断言 JS 的 MDI_FEAT_OFF=36，也断言 C 的 `!M[2]` 分支。
"""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
JS = os.path.join(ROOT, 'src', 'js', 'gpu_batch.js')

# M[] 下标（与上游 GB.stats() 读的编号一致；C 里是 extern u32 M[64]）。
MO = {
    'merge': 0, 'crumbs': 1, 'mdi': 2, 'merged': 3, 'draws': 4,
    'crumbsDropped': 5, 'crumbVotes': 6, 'badModules': 9, 'badPipelines': 10,
    'drawsKept': 11, 'slotBusy': 12, 'unknownCmd': 13, 'dupBinds': 14, 'frames': 20,
    'halfrate': 22, 'halfSkippedDispatches': 23, 'halfSkippedCopies': 24,
    'clamp': 40, 'clampCount': 41, 'clamped': 42, 'clampRejected': 43, 'clampAllocFailures': 44, 'hhasMiss': 45,
    'fieldModules': 46, 'fieldFolds': 47, 'fieldRejected': 48,
    'fmaModules': 49, 'fmaFolds': 50, 'fmaChainRejected': 51, 'fma': 52,
    'identModules': 53, 'identFolds': 54, 'identChainRejected': 55, 'ident': 56, 'grade': 57, 'graded': 62,
    # C1：计算管线同管线重复绑定被跳过（本项目新增，上游没有这一格）
    'dupCompute': 15,
}

# stats() 必须带的字段（本任务点名的上游 GB.stats 子集）。
STATS = ('merge', 'crumbs', 'mdi', 'merged', 'draws', 'crumbsDropped', 'badModules',
         'badPipelines', 'drawsKept', 'slotBusy', 'dupBinds', 'frames', 'halfrate',
         'halfSkippedDispatches', 'halfSkippedCopies', 'unknownCmd', 'wrapped', 'err')
STATS = STATS + ('clamp', 'clampCount', 'clamped', 'clampRejected', 'clampAllocFailures')
# P8：hhas 走满 64 格仍未命中 —— 这条静默路径必须可计数，否则「管线被判成可合并」无法证伪。
STATS = STATS + ('hhasMiss',)
# C1：计算管线重复绑定被跳过的次数（在线 A/B 时要能看出这条优化有没有生效）。
STATS = STATS + ('dupCompute',)
STATS = STATS + ('fmaModules', 'fmaFolds', 'fmaChainRejected', 'fma')
STATS = STATS + ('identModules', 'identFolds', 'identChainRejected', 'ident')

# 有专属包装的函数（special 表）。
SPECIAL = ('vkCmdDrawIndexedIndirect', 'vkCmdDrawIndirect', 'vkCmdBindPipeline', 'vkCmdFillBuffer',
           'vkEndCommandBuffer', 'vkBeginCommandBuffer', 'vkResetCommandBuffer', 'vkCreateShaderModule',
           'vkCreateGraphicsPipelines', 'vkCreateComputePipelines', 'vkCmdDispatch',
           'vkCmdDispatchIndirect', 'vkCmdCopyImage')


def read(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


def c_source(src):
    """C 正文只认 src/native/cmodule/gpu_batch.c（JS 里只剩 C 占位标记）。

    内插 ${...} 还没求值，原样保留在 .c 里（由 clean_base.load_c 填回）。
    """
    assert '/*__C_INCLUDE__:gpu_batch.c__*/' in src, 'JS 里没有 C 占位标记'
    with open(os.path.join(ROOT, 'src', 'native', 'cmodule', 'gpu_batch.c'),
              encoding='utf-8', newline='') as f:
        return f.read()


def squash(text):
    """去掉全部空白，用来做与上游写法逐字对齐的断言。"""
    return re.sub(r'\s+', '', text)


def strip_comments(text):
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    return re.sub(r'//[^\n]*', '', text)


def mo_table(src):
    m = re.search(r'var MO=\{([^}]*)\}', src, re.S)
    if not m:
        raise AssertionError('JS 里没有 MO 表')
    return {k: int(v, 0) for k, v in re.findall(r'([A-Za-z0-9_]+):(\d+)', m.group(1))}


class SourceTest(unittest.TestCase):
    def test_block_shape(self):
        src = read(JS)
        self.assertTrue(src.lstrip().startswith('/* gpu_batch.js'))
        self.assertIn('if(!globalThis.labGpuBatchArmed){', src)
        self.assertEqual(src.count('globalThis.labGpuBatchArmed=1;'), 1)
        self.assertIn('globalThis.labGpuBatch=(function(){', src)
        self.assertIn('return ST;', src)

    def test_load_has_no_side_effects(self):
        """泵每拍都会执行这个块：IIFE 之前只允许注释和守卫。"""
        src = read(JS)
        head = strip_comments(src[:src.index('globalThis.labGpuBatch=(function(){')])
        for bad in ('Interceptor', 'setTimeout', 'setInterval', 'findModuleByName',
                    'new CModule', 'Memory.alloc', 'File.'):
            self.assertNotIn(bad, head, bad)
        self.assertIn('globalThis.labGpuBatchArmed=1;', head)

    def test_install_is_scheduled_once(self):
        src = read(JS)
        self.assertEqual(src.count('setTimeout(install,0)'), 1)
        self.assertEqual(src.count('setInterval('), 0, '定时器一律递归 setTimeout，不用固定周期定时器')
        self.assertIn('setTimeout(tick,STATS_MS)', src)
        self.assertIn('STATS_MS=120000', src)

    def test_frame_fn_and_proc_hooks(self):
        src = read(JS)
        self.assertIn('FRAME_FN=0x209f6f0', src)
        self.assertIn('if(halfMask)globalThis.labFrameDispatch.add(cm.gb_frame);', src)
        self.assertIn("var exs=['vkGetDeviceProcAddr','vkGetInstanceProcAddr'];", src)
        self.assertIn('vkGetInstanceProcAddr', src)
        self.assertEqual(len(re.findall(r"exs=\[[^\]]*\]", src)), 1)
        self.assertIn('wrapName(this.n,r)', src)
        self.assertIn('r.replace(w)', src)
        self.assertIn('if(ret.equals(WR[name]))return ret;', src)
        self.assertIn('R.add(8*i).writePointer(ret);GB.asked[name]=1;', src)

    def test_minimal_wrap_set_when_merge_off(self):
        """上游 :380 的那行逻辑保留（含 wantClamp 的 vkCreateShaderModule 例外）。"""
        src = read(JS)
        line = "if(!wantMerge&&name!=='vkCmdFillBuffer'&&!(halfMask&&AMORT.indexOf(name)>=0)&&!((wantClamp||wantFma||wantIdent||globalThis.labGrade)&&name==='vkCreateShaderModule'))return ret;"
        self.assertIn(squash(line), squash(src))
        m = re.search(r'var AMORT=\[([^\]]*)\];', src)
        self.assertTrue(m)
        self.assertEqual(len(re.findall(r"'vk[A-Za-z]+", m.group(1))), 7)
        self.assertIn("if(wantClamp&&name==='vkCreateDescriptorSetLayout'){oldmapLayoutHook(ret);return ret;}", src)

    def test_multi_draw_indirect_feature_offset_36(self):
        src = read(JS)
        self.assertIn('MDI_FEAT_OFF=36', src)

    def test_cmodule_and_cells_are_kept_alive(self):
        """CModule / cell 不挂到长期对象上会被 GC 回收：代码页一还回去，引擎下次调包装函数就崩
        （真机 2026-12-14：WZM_Main SEGV_ACCERR，pc == fault addr）。"""
        src = read(JS)
        m = re.search(r'GB\.keep=\{([^}]*)\};', src)
        self.assertTrue(m, 'GB.keep 缺失')
        for name in ('cm', 'M', 'R', 'WR', 'S', 'G', 'HB', 'HM', 'KM', 'VM', 'KP', 'VP', 'CC'):
            self.assertIn(name + ':', m.group(1), name)
        self.assertEqual(src.count('add(MDI_FEAT_OFF)'), 3, 'sup 读 + was 读 + 写')
        self.assertIn('sup.add(MDI_FEAT_OFF).readU32()', src)
        self.assertIn('f.add(MDI_FEAT_OFF).writeU32(1);', src)
        self.assertIn('1000059000', src, 'pNext 里的 VkPhysicalDeviceFeatures2')
        self.assertIn('ci.add(64).readPointer()', src, 'VkDeviceCreateInfo.pEnabledFeatures')
        self.assertIn("GB.mdi=was?'already on':'enabled';", src)
        self.assertIn("else GB.mdi='not supported';", src)
        # 设备不支持时一次都不合并：M[2] 不置位 -> mergeable() 直接 0。
        self.assertIn('M.add(4*MO.mdi).writeU32(1);', src)

    def test_unknown_cmd_turns_merge_off(self):
        src = read(JS)
        self.assertIn("if(name.indexOf('vkCmd')===0&&GB.unknown.indexOf(name)<0){", src)
        self.assertIn('GB.unknown.push(name);M.add(4*MO.unknownCmd).writeU32(1);', src)
        self.assertIn("logx({state:'merge off',unknownCmd:name});", src)

    def test_halfrate_default_is_class1_only(self):
        src = read(JS)
        self.assertIn("var hr=String(CFG.gpu_halfrate||'1'),halfMask=hr==='0'?0:(hr==='3'?3:1);", src)
        self.assertIsNone(re.search(r'halfMask\s*=\s*3\b', src), '默认不许把 class 2 打开')
        self.assertIn('M.add(4*MO.halfrate).writeU32(mask&3);', src, 'half(mask) 是给人在别处 A/B 用的显式入口')
        self.assertIn('class 2', src)
        self.assertIn('Adreno 660', src)
        self.assertIn('M.add(4*MO.halfrate).writeU32(halfMask);', src)

    def test_config_defaults(self):
        src = read(JS)
        self.assertIn("'/sdcard/Android/media/com.activision.callofduty.wzm310x/'", src)
        self.assertIn("MEDIA+'labGpu.json'", src)
        self.assertIn("String(CFG.gpu_batch||'1')!=='0'", src)
        self.assertIn("String(CFG.gpu_crumbs||'1')!=='0'", src)
        self.assertIn("String(CFG.gpu_halfrate||'1')", src)
        self.assertIn("String(CFG.oldmap_clamp||'1')!=='0'", src)
        self.assertIn('JSON.parse(File.readAllText(', src)
        self.assertIn('catch(_){CFG={};}', src, '读失败视为 {}')
        self.assertEqual(src.count('File.readAllText('), 1, '配置只读一次')

    def test_failure_paths_skip_once(self):
        src = read(JS)
        for why in ("'no-cmodule'", "'no-frida'", "'no-libvulkan'"):
            self.assertIn(why, src, why)
        # 30 s 没见到 vkCreateDevice 只报事实（不改状态），晚到的 device 仍会接上
        self.assertIn("logx({state:'no-device-yet',afterMs:DEV_PROBE_MS", src)
        self.assertIn("function skipped(why){ST.state='skipped';ST.err=why;logx({state:'skipped',why:why});}", src)
        self.assertIn("if(GB.devSeen)return;", src)
        self.assertNotIn('retry', src.lower())

    def test_stats_surface(self):
        src = read(JS)
        self.assertIn('ST.stats=stats;', src)
        self.assertIn('ST.set=function(merge,crumbs){', src)
        self.assertIn('ST.half=function(mask){', src)
        self.assertIn("var ST={state:'pending',err:''};", src)
        body = src[src.index('function stats(){'):src.index('/* 对局内的在线 A/B')]
        for key in STATS:
            self.assertIn(key + ':', body, key)


class CSourceTest(unittest.TestCase):
    def setUp(self):
        self.src = read(JS)
        self.c = c_source(self.src)
        self.sq = squash(self.c)

    def test_c_uses_our_own_typedefs(self):
        for tok in ('typedef unsigned int u32;', 'typedef unsigned long long u64;',
                    'typedef unsigned char u8;'):
            self.assertIn(tok, self.c, tok)
        for bad in ('glib', 'guint', 'g_malloc', 'g_free', '#include', 'printf'):
            self.assertNotIn(bad, self.c, bad)
        # clamp 的临时 SPIR-V 输出用 libc malloc/free（JS imports 显式传进来），不引 glib。
        self.assertIn('typedef int (*fcsm)(void*,const void*,const void*,u64*);', self.c)
        self.assertIn('extern void *malloc(unsigned long);', self.c)
        self.assertIn('extern void free(void *);', self.c)

    def test_c_cells_and_structures(self):
        for tok in ('extern volatile u32 M[64];', 'extern void * volatile R[${NR}];',
                    'typedef struct { void * volatile key; u32 kind, cnt, stride, pad; u64 buf, off; } P;',
                    'extern P S[64];', 'typedef struct { void * volatile key; u64 pipe; u32 blocked, pad; } GP;',
                    'extern GP G[64];', 'extern volatile u64 HB[8192];', 'extern volatile u64 HM[8192];',
                    'typedef struct { void * volatile key; u32 cls, par; u64 pipe; } CCE;', 'extern CCE CC[64];'):
            self.assertIn(tok, self.c, tok)

    def test_hashes_match_upstream(self):
        self.assertIn('v^=v>>29;v*=0xbf58476d1ce4e5b9ULL;v^=v>>32;return(u32)(v&8191);', self.sq)
        self.assertIn('v^=v>>17;v*=0x9e3779b97f4a7c15ULL;return(u32)(v>>58);', self.sq)
        self.assertIn('staticvoidhput(volatileu64*h,u64v)', self.sq)
        self.assertIn('staticinthhas(volatileu64*h,u64v)', self.sq)

    def test_merge_off_paths_in_c(self):
        # M[13] = 出现未登记的 vkCmd*：立刻关合并；M[2] = multiDrawIndirect 没打开。
        self.assertIn('if(!M[0]||!M[2]||M[13])return0;', self.sq)
        self.assertIn('13出现未登记的vkCmd*（合并已关）', self.sq)
        self.assertIn('第36字节', self.sq)
        self.assertIn('multiDrawIndirect', self.c)
        self.assertIn('M.add(4*MO.unknownCmd).writeU32(1);', self.src)

    def test_draw_run_merge(self):
        # 连续、drawCount==1、同 buffer/stride、紧接上一条记录 -> 合并；单次上限 1024。
        self.assertIn('off>=p->off&&off-p->off==(u64)p->cnt*stride&&cnt<=1024u-p->cnt', self.sq)
        self.assertIn('if(!ok||cnt!=1||stride<(kind==1?20u:16u))', self.sq)
        self.assertIn('voidw_di(void*c,u64buf,u64off,u32cnt,u32stride){draw(1,c,buf,off,cnt,stride);}', self.sq)
        self.assertIn('voidw_dn(void*c,u64buf,u64off,u32cnt,u32stride){draw(2,c,buf,off,cnt,stride);}', self.sq)

    def test_duplicate_graphics_bind_is_skipped(self):
        self.assertIn('if(bp==0){GP*g=&G[six(c)];if(g->key==c&&g->pipe==pipe){M[14]++;return;}}', self.sq)

    def test_duplicate_compute_bind_is_skipped(self):
        """C1：绑同一计算管线是 Vulkan 定义的 no-op，跳过只省 driver/CPU 提交（不改命令流语义）。

        依据（runtime）：docs/GPU-PASSES.md §8.3 —— 1 秒 7863 次 compute bind 里连续完全相同 1078 次
        （13.7%，≈18 次/帧）。图形管线那条（M[14]）不动，两条路径各自记账。
        """
        self.assertIn('if(bp==1){CCE*e=&CC[six(c)];if(e->key==c&&e->pipe==pipe){M[15]++;return;}}', self.sq)
        # compute bind point 与已记录的图形状态独立：非重复计算绑定不先冲刷待合并 draw；图形绑定保持原顺序。
        self.assertIn('return;}}if(bp!=1)gb_flush(c);if(bp==1)', self.sq)
        self.assertNotIn('return;}}gb_flush(c);if(bp==1)', self.sq)
        # 记住句柄与 class 的唯一位置：绑定之后、透传给 driver 之前（跳过路径不改 class，因为管线没变）。
        self.assertIn('if(bp==1){CCE*e=&CC[six(c)];if(e->key==c){e->cls=mget(KP,VP,pipe);e->pipe=pipe;}}', self.sq)
        # 每条命令缓冲开始时必须清掉上次的管线（否则会误跳过真正的第一次绑定）。
        self.assertIn('e->key=c;e->cls=0;e->par=M[20];e->pipe=0;', self.sq)
        # CCE 多了一个 8 字节句柄字段：JS 的 cell 必须跟着放大（64*24），否则越界写别的 cell。
        self.assertIn('typedefstruct{void*volatilekey;u32cls,par;u64pipe;}CCE;', self.sq)
        self.assertIn('CC=cell(64*24)', self.src)
        self.assertNotIn('CC=cell(64*16)', self.src)
        # 旧计数与旧哈希约束一个都不许动。
        self.assertIn('if(!M[0]||!M[2]||M[13])return0;', self.sq)
        self.assertIn('if(g->blocked){M[11]++;return0;}', self.sq)
        self.assertIn('g->key=c;g->pipe=pipe;g->blocked=M[10]&&hhas(HB,pipe)?1u:0u;', self.sq)
        self.assertIn('v^=v>>29;v*=0xbf58476d1ce4e5b9ULL;v^=v>>32;return(u32)(v&8191);', self.sq)

    def test_crumb_drop(self):
        for tok in ('if(size==4&&off==0&&data!=0)', 'if(M[1]&&M[6]>3000&&buf==cand){M[5]++;return;}',
                    '((ffill)R[${IDX.vkCmdFillBuffer}])(c,buf,off,size,data);'):
            self.assertIn(tok, self.sq, tok)

    def test_halfrate_c_side(self):
        for tok in ('staticintskipc(void*c)', 'return(int)(e->par&1);', '!(M[22]&e->cls)',
                    'e->par=M[20];', 'voidgb_frame(void*ic){M[20]++;}',
                    'if(e->key==c&&e->cls==1&&skipc(c)){M[24]++;return;}',
                    'if(skipc(c)){M[23]++;return;}'):
            self.assertIn(tok, self.sq, tok)
        # class 1 / class 2 的入口名映射与上游一致；class 2 只有在掩码含 2 时才生效。
        self.assertIn('if(pre(nm,"cs_update_msm_prepass",nb))*cls=1;', self.sq)
        self.assertIn('pre(nm,"cs_light_sensor",nb)||pre(nm,"cs_sample_neural_lightgrid",nb)||pre(nm,"cs_del_sh_sample_lightgrid",nb)', self.sq)

    def test_clamp_want_gate_uses_live_oldmap_state(self):
        src = read(JS)
        # 上游：OLDMAPS.length>0 && String(gs.oldmap_clamp||'1')!=='0'。这里 OLDMAPS 换成实时探测。
        self.assertIn('var wantClamp=haveOld&&String(CFG.oldmap_clamp||\'1\')!==\'0\';', src)
        self.assertIn("globalThis.ProjectWZMOldMapsFound", src)
        self.assertIn("globalThis.labOmProbe&&typeof globalThis.labOmProbe.probe==='function'", src)
        self.assertIn("if((!omf||!omf.length)&&globalThis.labOmProbe", src)
        self.assertIn("globalThis.labOmProbe.probe();", src)
        # 不等 oldmap 块自己的 1.5 s 定时器：install(0) 里同步读/探测。
        self.assertNotIn('labOmProbe.probe();setTimeout', src)
        # 没旧图 / oldmap_clamp=0 时 M[40] 必须为 0；门控全关与 clamp 也要允许 install 继续。
        self.assertIn('M.add(4*MO.clamp).writeU32(wantClamp?1:0);', src)
        self.assertIn('if(!globalThis.labGrade&&!wantMerge&&!wantCrumbs&&!halfMask&&!wantClamp&&!wantFma&&!wantIdent){ST.state=\'off\';', src)
        self.assertIn("var wantFma=String(CFG.gpu_fma??'1')!=='0';", src)
        self.assertIn('M.add(4*MO.fma).writeU32(wantFma?1:0);', src)
        self.assertIn("var wantIdent=String(CFG.gpu_ident??'1')!=='0';", src)
        self.assertIn('M.add(4*MO.ident).writeU32(wantIdent?1:0);', src)
        self.assertIn('if (M[52] && (mask & SPV_FMA)) {', c_source(src))
        self.assertIn("logx({msg:'bindless image index clamp on (converted maps installed)'})", src)
        self.assertNotIn('glib.h', src)
        self.assertNotIn('__wzmPhys', src)
        self.assertNotIn('oldmap_clamp.js', src[src.index('var MO={'):])
        # B1 的 labOmProbe 必须在 boot 期就存在，否则 install() 的同步 probe 读不到、
        # M[40] 恒为 0（12-17 日志已见 clamp:0 + 旧图已装）。由 test_clean_base 锁锚点顺序。

    def test_layout_294_hook_and_m40_m41(self):
        src = read(JS)
        self.assertIn('function oldmapLayoutHook(p){', src)
        self.assertIn("if(GB.layoutHooked)return; GB.layoutHooked=true;", src)
        self.assertIn('var n=ci.add(20).readU32(),bs=ci.add(24).readPointer(); if(bs.isNull()||n>4096)return;', src)
        self.assertIn('for(var i=0;i<n;i++){var e=bs.add(24*i); if(e.readU32()===294){var cnt=e.add(8).readU32();', src)
        self.assertIn('if(cnt>0&&!M.add(4*MO.clampCount).readU32()){M.add(4*MO.clampCount).writeU32(cnt);', src)
        self.assertIn("msg:'bindless image array (binding 294): '+cnt+' descriptors'", src)
        body = src[src.index('function stats(){'):src.index('/* 对局内的在线 A/B')]
        for key in ('clamp', 'clampCount', 'clamped', 'clampRejected', 'clampAllocFailures'):
            self.assertIn('u(MO.%s)' % key, body, key)

    def test_spv_clamp_contract(self):
        sq = self.sq
        # 入口校验、binding 294 的 decoration、32-bit unsigned int 类型、GLSL.std.450 和首函数定位。
        for tok in ('if(words<5||code[0]!=0x07230203u||!code[3]||code[3]>0x3fffffu)return0;',
                    'if(op==71&&n>=4&&code[i+2]==33&&code[i+3]==294&&!spv_isvar(vars,nvar,code[i+1])){',
                    'if(nvar==8)return0;vars[nvar++]=code[i+1];',
                    'if(op==21&&n==4&&code[i+2]==32&&code[i+3]==0&&!tuint)tuint=code[i+1];',
                    'pre((constchar*)&code[i+2],"GLSL.std.450",(n-2)*4)',
                    'if(op==54&&!first_fn)first_fn=i;',
                    'if((op==65||op==66)&&n>=5&&spv_isvar(vars,nvar,code[i+3]))nac++;',
                    'if(!nvar||!tuint||!glsl||!first_fn||!after_deco||after_deco>=words)return0;',
                    'if(!nac)return0;',
                    'u32mx=M[41]?M[41]-1:208895;',
                    'spv_isvar(constu32*vars,intnvar,u32id)',
                    'if(op==28&&n==4&&code[i+1]==arrty)lenid=code[i+3];',
                    'u32arrlen=0xffffffffu;',
                    'if(arrlen&&arrlen-1<mx)mx=arrlen-1;'):
            self.assertIn(tok, sq, tok)
        # 65/66 的 word4 是首个 index；OpLoad 是 61（word4 是 MemoryAccess），不匹配改写条件。
        # 注入的 OpExtInst(UMin) 以 tuint 为 Result Type，因此 index 的 Result Type 必须恰为 tuint。
        for tok in ('staticintspv_rtop(u32op)',
                    'u32tyN=bound,*ty=out+(cap-tyN);for(u32j=0;j<tyN;j++)ty[j]=0;',
                    'if(spv_rtop(op)&&n>=3&&code[i+2]<tyN)ty[code[i+2]]=code[i+1];',
                    '&&n>=5&&spv_isvar(vars,nvar,code[i+3])&&code[i+4]<tyN&&ty[code[i+4]]==tuint)nac++;',
                    '&&n>=5&&spv_isvar(vars,nvar,code[i+3])&&code[i+4]<tyN&&ty[code[i+4]]==tuint){'):
            self.assertIn(tok, sq, tok)
        # ty 只有原 code[3] 项；bound 在分配 id 后变大，index 边界必须仍用 tyN（原 bound）。
        self.assertNotIn('code[i+4]<bound', sq)
        self.assertIn('OpInBoundsAccessChain(66)', self.c)
        self.assertIn('OpLoad(61)', self.c)
        # 只插一个上界常量 + 每条 access 的 GLSL UMin(38)；旧实现多余的 AND 掩码已删除。
        for tok in ('u32c_max=bound++,id0=bound;bound+=nac;',
                    'out[o++]=(4u<<16)|43;out[o++]=tuint;out[o++]=c_max;out[o++]=mx;',
                    'out[o++]=(7u<<16)|12;out[o++]=tuint;out[o++]=t;out[o++]=glsl;out[o++]=38;out[o++]=code[i+4];out[o++]=c_max;',
                    'for(u32j=0;j<n;j++)out[o+j]=code[i+j];out[o+4]=t;o+=n;i+=n;continue;',
                    'out[3]=bound;*outw=o;returnout;',
                    'if(!out){M[44]++;return0;}'):
            self.assertIn(tok, sq, tok)
        self.assertNotIn('c_mask', sq)
        self.assertNotIn('(5u<<16)|199', sq)
        # w_sm 只在 M[40] 时重写；失败回退原 module 并计数；成功计数；free 输出。
        for tok in ('if(M[40]&&(mask&SPV_CLAMP)){',
                    'next=spv_clamp(code,words,&words);',
                    'next=spv_fma(code,words,&words,&nf);',
                    'next=spv_fields(code,words,&words,&folds);',
                    'next=spv_ident(code,words,&words,&nid);',
                    'if(next){if(owned)free(owned);code=owned=next;}',
                    'info.bytes=words*4;info.code=code;',
                    'if(clamped){if(!r)M[42]++;elseM[43]++;}',
                    'if(r!=0)r=((fcsm)R[${IDX.vkCreateShaderModule}])(d,ci,al,out);'):
            self.assertIn(tok, sq, tok)
        # 原有 DrawID 拦截仍然只认 4426（没有搬上游 4424..4427 的放宽）。
        self.assertIn('if(op==71&&wc>=4&&w[i+2]==11&&w[i+3]==4426)*bad=1;', sq)
        self.assertNotIn('w[i+3]>=4424', sq)
        self.assertIn('if(pre(nm,"cs_update_msm_prepass",nb))*cls=1;', sq)
        # 计数器编号与 JS MO 表一致，且 M[42]/[43]/[44] 只出现在 clamp 路径。
        for n in (40, 41, 42, 43, 44):
            self.assertIn('M[%d]' % n, self.c, 'M[%d] 是 clamp 的计数器' % n)

    def test_generic_wrapper_generation(self):
        # 未登记名字的包装函数由 CS 追加生成：下标取 IDX（NAMES 的位置），12 个 void* 透传。
        self.assertIn("CS+='void w'+i+'(void *a, void *b,", self.src)
        self.assertIn("((fn12)R['+i+'])", self.src)
        self.assertIn("CS+='void w'+i+'(void *c, '+ps.join", self.src)
        self.assertIn('var FLOATS={vkCmdSetDepthBias:3,vkCmdSetLineWidth:1,vkCmdSetDepthBounds:2};', self.src)
        self.assertIn("malloc:libc.getExportByName('malloc'),free:libc.getExportByName('free')});", self.src)
        self.assertIn("var libc=Process.getModuleByName('libc.so');", self.src)
        m = re.search(r'var special=\{([^}]*)\}', self.src, re.S)
        for name in SPECIAL:
            self.assertIn(name + ':', m.group(1), name)


class IndexTest(unittest.TestCase):
    def test_mo_indices_match_upstream(self):
        self.assertEqual(mo_table(read(JS)), MO)

    def test_stats_reads_through_mo(self):
        src = read(JS)
        body = src[src.index('function stats(){'):src.index('/* 对局内的在线 A/B')]
        self.assertIn('function u(o){return M?M.add(4*o).readU32():0;}', src)
        for key in STATS:
            if key in ('mdi', 'unknownCmd', 'wrapped', 'err'):
                continue
            self.assertIn('u(MO.%s)' % key, body, key)


if __name__ == '__main__':
    unittest.main(verbosity=2)
