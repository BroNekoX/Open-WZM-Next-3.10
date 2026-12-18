# -*- coding: utf-8 -*-
"""C 源码搬家后的构建期契约：C 只有一个来源（src/native/cmodule/*.c）。

    python tests/python/test_c_sources.py
    python -m unittest discover -s tests/python -p 'test_*.py'

四层，全部离线、不写产物：
  1) 接线：src/js 里每个 C 占位标记都登记在 clean_base.C_INCLUDES 里，.c 文件真的存在；
     登记表里也不许有没人引用的死条目；
  2) 搬家：六个 JS 块里不再有超过 40 行的 C 正文（任何 .c 的连续 40 行都不许在 JS 里
     逐字出现），.c 文件是 UTF-8 + LF、末尾恰好一个换行、非空；
  3) load_c：缺文件 / 空文件 / CRLF 都 die（SystemExit），不静默跳过；
     默认返回「能放进 JS 单引号字符串」的转义文本；
  4) 内联：js_src 展开幂等，展开后正文只出现一次（不会同一份 C 两份来源）。
"""
import os
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
os.chdir(ROOT)
import clean_base as C  # noqa: E402

JS_BLOCKS = ('br_director.js', 'gpu_batch.js', 'pool_fast.js', 'kbm.js',
             'oldmap_install.js', 'perf_stats.js', 'offline_start.js', 'resource_alldl.js',
             'resource_manager.js', 'snd_replace.js', 'lan_fix.js')
MARKERS = {'br_director.js': 1, 'gpu_batch.js': 1, 'pool_fast.js': 1,
           'kbm.js': 1, 'oldmap_install.js': 2, 'perf_stats.js': 1, 'offline_start.js': 1,
           'resource_alldl.js': 1, 'resource_manager.js': 1, 'snd_replace.js': 1,
           'lan_fix.js': 1}
NL = chr(10)
CR = chr(13)
BS = chr(92)


def read(path):
    with open(path, encoding='utf-8', newline='') as f:
        return f.read()


def js_text(name):
    return read(os.path.join('src', 'js', name))


def c_path(name):
    return os.path.join(C.CMODULE, name)


def c_text(name):
    return read(c_path(name))


class WiringTest(unittest.TestCase):
    def test_every_marker_has_a_registered_c_file(self):
        found = set()
        for name in JS_BLOCKS:
            marks = C.C_INCLUDE_RE.findall(js_text(name))
            self.assertTrue(marks, name + ' 里没有 C 占位标记')
            for m in marks:
                self.assertIn(m, C.C_INCLUDES, '%s 的标记没登记: %s' % (name, m))
                self.assertTrue(os.path.exists(c_path(m)), '缺 ' + m)
                found.add(m)
        self.assertEqual(found, set(C.C_INCLUDES), 'C_INCLUDES 里有没人引用的死条目')

    def test_marker_count_per_block(self):
        got = {n: len(C.C_INCLUDE_RE.findall(js_text(n))) for n in JS_BLOCKS}
        self.assertEqual(got, MARKERS)


class NoCBodyInJsTest(unittest.TestCase):
    WINDOW = 40
    STEP = 20   # 步长小于窗口：任何连续 40 行都至少落在一个采样窗口里

    def test_no_c_block_of_40_lines_left_in_js(self):
        for js in JS_BLOCKS:
            src = js_text(js)
            for name in C.C_INCLUDES:
                lines = c_text(name).splitlines()
                for k in range(0, max(0, len(lines) - self.WINDOW + 1), self.STEP):
                    block = NL.join(lines[k:k + self.WINDOW])
                    self.assertNotIn(block, src, '%s 里还留着 %s 第 %d 行起的 %d 行 C 正文'
                                     % (js, name, k + 1, self.WINDOW))

    def test_c_files_are_utf8_lf_with_single_final_newline(self):
        for name in C.C_INCLUDES:
            text = c_text(name)
            self.assertTrue(text.strip(), name + ' 是空的')
            self.assertNotIn(CR, text, name + ' 里有 CR（统一 LF）')
            self.assertTrue(text.endswith(NL), name + ' 末尾没有换行')
            self.assertFalse(text.endswith(NL + NL), name + ' 末尾有多个换行')
            text.encode('utf-8')   # 读得出来 + 编得回去 = UTF-8


class LoadCTest(unittest.TestCase):
    def test_missing_file_dies(self):
        with self.assertRaises(SystemExit):
            C.load_c('definitely_not_here.c')

    def test_unregistered_marker_dies(self):
        with self.assertRaises(SystemExit):
            C.expand_c_includes('`/*__C_INCLUDE__:definitely_not_here.c__*/`')

    def test_marker_must_be_quoted(self):
        # 没被引号包住 = 拼出来是语法坏掉的 JS：构建期就停，不猜
        with self.assertRaises(SystemExit):
            C.expand_c_includes('/*__C_INCLUDE__:kbm.c__*/')

    def test_empty_and_crlf_die(self):
        saved = C.CMODULE
        with tempfile.TemporaryDirectory() as td:
            try:
                C.CMODULE = td
                with open(os.path.join(td, 'empty.c'), 'w', encoding='utf-8', newline='') as f:
                    f.write('')
                with self.assertRaises(SystemExit):
                    C.load_c('empty.c')
                with open(os.path.join(td, 'crlf.c'), 'w', encoding='utf-8', newline='') as f:
                    f.write('int x;' + CR + NL)
                with self.assertRaises(SystemExit):
                    C.load_c('crlf.c')
            finally:
                C.CMODULE = saved

    def test_default_is_single_quote_escape(self):
        saved = C.CMODULE
        with tempfile.TemporaryDirectory() as td:
            try:
                C.CMODULE = td
                body = 'a' + chr(39) + 'b' + BS + 'c' + NL + 'd'
                with open(os.path.join(td, 'x.c'), 'w', encoding='utf-8', newline='') as f:
                    f.write(body)
                want = 'a' + BS + chr(39) + 'b' + BS + BS + 'c' + BS + 'n' + 'd'
                self.assertEqual(C.load_c('x.c'), want)
            finally:
                C.CMODULE = saved


class ExpandTest(unittest.TestCase):
    def test_expand_is_idempotent(self):
        src = js_text('kbm.js')
        once = C.expand_c_includes(src)
        self.assertNotIn('__C_INCLUDE__', once)
        self.assertEqual(C.expand_c_includes(once), once)
        self.assertEqual(C.js_src('src', 'js', 'kbm.js'), once)

    def test_expanded_text_has_the_c_body_once(self):
        for js in JS_BLOCKS:
            src = js_text(js)
            was = C.expand_c_includes(src)
            for name in set(C.C_INCLUDE_RE.findall(src)):
                quote, mode, strip, interp = C.C_INCLUDES[name]
                want = c_text(name)
                if strip and want.endswith(NL):
                    want = want[:-1]
                if mode != 'raw':
                    want = C.js_escape(want, quote=quote, mode=mode)
                self.assertEqual(was.count(want), 1, '%s 里 %s 的正文不是恰好一份' % (js, name))

    def test_raw_c_with_backslashes_uses_string_raw(self):
        # mode=raw 的 C 正文不转义反斜杠：普通 JS 模板会把 C 的 '\\n' 变成真换行，
        # C 编译器就报 missing terminating quote（6.6.0 的 alldl 现场）。
        for js in JS_BLOCKS:
            src = js_text(js)
            for name in set(C.C_INCLUDE_RE.findall(src)):
                quote, mode, strip, interp = C.C_INCLUDES[name]
                if mode != 'raw' or BS not in c_text(name):
                    continue
                marker = '/*__C_INCLUDE__:%s__*/' % name
                at = src.index(marker)
                before = src[max(0, at - 16):at]
                self.assertTrue(before.endswith('String.raw`'),
                                '%s: 含反斜杠的 raw C %s 必须放进 String.raw 模板' % (js, name))


if __name__ == '__main__':
    unittest.main(verbosity=2)
