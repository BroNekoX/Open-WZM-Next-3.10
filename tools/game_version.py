"""Single WZM Next version contract shared by the bootstrap page and Nexter."""
import os
import re
import tempfile
from pathlib import Path

import paths

TAG = re.compile(r'([1-9][0-9]{0,8})\((v[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.]+)*)\)')
BETA = re.compile(r'v([1-9][0-9]{0,4})\.([0-9])\.([0-9])-beta([1-9][0-9]?)', re.I)
TOKEN = b'{{WZM_NEXT_VERSION}}'


def beta_code(name):
    match = BETA.fullmatch(name)
    if not match:
        raise ValueError('自动编号需要 vX.Y.Z-betaN，Y/Z 各一位，N 范围 1..99；其他命名请指定 --code')
    major, minor, patch, beta = map(int, match.groups())
    return major * 10000 + minor * 1000 + patch * 100 + beta


def parse(text):
    match = TAG.fullmatch(text.strip())
    if not match:
        raise ValueError('无效的 WZM Next 版本标记')
    code, name = int(match[1]), match[2]
    if BETA.fullmatch(name) and beta_code(name) != code:
        raise ValueError('Beta 版本名和数字版本不一致')
    return code, name


def current():
    return parse(Path(paths.GAME_VERSION).read_text('ascii'))


def select(name, code=None):
    code = beta_code(name) if code is None else code
    text = f'{code}({name})'
    target = parse(text)
    old = current()
    if target == old:
        return
    if code <= old[0] or name == old[1]:
        raise ValueError('新版本的数字编号必须递增，版本名不能重复')
    write((text + '\n').encode('ascii'))


def write(data):
    file = Path(paths.GAME_VERSION)
    with tempfile.NamedTemporaryFile(dir=file.parent, delete=False) as tmp:
        tmp.write(data)
    os.replace(tmp.name, file)


def render(template):
    if template.count(TOKEN) != 1:
        raise ValueError('启动页必须恰好包含一个 WZM Next 版本占位符')
    code, name = current()
    return template.replace(TOKEN, f'{code}({name})'.encode('ascii'))
