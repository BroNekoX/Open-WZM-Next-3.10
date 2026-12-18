# -*- coding: utf-8 -*-
"""启动页静态检查：脚本语法、id 唯一、主要标签配对、外部资源引用。

    python tools/check_page.py [src/web/index.html]
"""
import os
import re
import subprocess
import sys
import tempfile

PAIRS = ('div', 'article', 'header', 'footer', 'section', 'button', 'ul', 'li', 'p', 'span')


def main():
    p = sys.argv[1] if len(sys.argv) > 1 else 'src/web/index.html'
    if not os.path.exists(p):
        sys.exit('缺文件 ' + p)
    s = open(p, encoding='utf-8').read()
    ok = True
    print('[page] %s  %s bytes' % (p, format(len(s.encode()), ',')))

    ids = re.findall(r'\bid="([^"]+)"', s)
    dup = sorted({i for i in ids if ids.count(i) > 1})
    print('[page] id 共 %d 个，重复: %s' % (len(ids), dup or '无'))
    ok = ok and not dup

    for tag in PAIRS:
        o = len(re.findall(r'<' + tag + r'[\s>]', s))
        c = len(re.findall(r'</' + tag + r'>', s))
        if o != c:
            print('[page] <%s> 开 %d 闭 %d  %s' % (tag, o, c, '不匹配'))
            ok = False

    scripts = re.findall(r'<script(?:\s[^>]*)?>(.*?)</script>', s, re.S)
    print('[page] inline <script> %d 块' % len(scripts))
    for n, code in enumerate(scripts, 1):
        if not code.strip():
            continue
        f = tempfile.NamedTemporaryFile('w', suffix='.js', delete=False, encoding='utf-8')
        f.write(code)
        f.close()
        r = subprocess.run(['node', '--check', f.name], capture_output=True, text=True)
        os.unlink(f.name)
        if r.returncode != 0:
            print('[page] 脚本 %d 语法错误:\n%s' % (n, (r.stderr or '')[-600:]))
            ok = False
    ext = [u for u in re.findall(r'(?:src|href)="([^"]+)"', s) if u.startswith(('http://', 'https://', '//'))]
    print('[page] 外部资源: %s' % (ext or '无'))
    ok = ok and not ext
    print('[page] %s' % ('PASS' if ok else 'FAIL'))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
