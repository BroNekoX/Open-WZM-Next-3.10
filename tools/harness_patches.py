# -*- coding: utf-8 -*-
"""基线源补丁（严格受控）：只允许对基线 harness 的「精确原文片段」做一次替换。

    import harness_patches
    js = harness_patches.apply(js)      # before -> after（已打过则幂等）
    js = harness_patches.restore(js)    # after -> before（逐字节还原，供 mask_controlled 对比）
    manifest['patches'] = harness_patches.describe()

为什么需要它：/* GENERATED:<name> */ 块只能插在泵的分派里，改不到基线 IIFE 的局部函数
（例如配装树的 setPath）。把基线函数整段抄进生成块等于镜像实现，两份必然分叉。这里只许
registry 里登记、模块里复核过摘要的补丁；新增一条要同时改 registry / REVIEWED / 测试 / 决策文档。

约定：
- before / after 是逐字节精确文本，before 取自 unpacked/harness/baseline.js（只读）。
- apply 只在 before 恰好出现 1 次、after 出现 0 次时替换；已打过（after 恰好 1 次、
  before 0 次）原样返回。半匹配、多个、before/after 同现、都没有 -> PatchError。
- restore 是 apply 的逆：after 恰好 1 次时换回 before；已经是 before 时原样返回。
- 纯函数：不读环境、不写文件、不碰网络/设备；registry 只在 import 时读一次（PATCHES）。
"""
import hashlib
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REGISTRY_REL = 'src/harness/patches.json'
REGISTRY_PATH = os.path.join(ROOT, REGISTRY_REL)


class PatchError(RuntimeError):
    """补丁文本不匹配 / registry 未复核。调用方不许吞掉。"""


# 已复核补丁：id -> (before_sha256, after_sha256)。
# 这不是可以随手扩的白名单：新增一条必须同时改 src/harness/patches.json、本表、
# tests/python/test_harness_patches.py 和 docs/decisions/0003-harness-patches.md。
REVIEWED = {
    'equipment-store-otherwzm-records': (
        '4e556ecdbae54158b996e5bb285dc7b29d07592fe746bcbc05bfd83adba0e1db',
        '83e680181e2dcf0f1852981dfc7e8298108cdf3a7fad7c0323b2d2f44ef99226',

    ),
    'boot-retry-reset-counters': (
        'e261f8654502c19505ed0079ff6a4396af040bceb018d1a52af6eb2329a1a639',
        '6295767cca397298d4b74d7e3d943f6bd8d950d6bc01161bb834f9b424971d53',
    ),
    'pump-lost-reset-vm': (
        '3ed6b7b8ac5c160d72243ad4496b4f36b1d81c0282484d4b23b3dfa9c1913050',
        '25cd71f47d7e5c7aa3a90e18690ed6d3c8fc9611c0519e191e894280a4bcd6e0',
    ),
    'combat-ammo-firearms-only': (
        '1aaa99e9df46be616b143b265299439982e7322dc303e243e4f00c63f3e675ef',
        'f4696ff468296e86aca2a2382e0f374d47b5d41946fde45f3b44c56fa1957adb',
    ),
    'crash-export-tail-ldir': (
        '28f054af25b601f85a1f8657a7d6f6f995b933dfb943e25adce6f027a7c4b43d',
        '6c96592594343134e6a8c94be3209e3f6d9666e6f0a163f927fef8c2689070ac',
    ),
    'crash-export-frames24': (
        '1b1033d288df130a251732336b13c660aab3e8b97b40b22c54b533886b2d10a1',
        '375cfee25668d44b9d4e120b559ff2f6b51d3083163cc3c4469005360e619961',
    ),
    'crash-export-last-ldir': (
        '32532d6ae4fc33330e5b426cd6f79ede6585fda7e12559fbce79701f77987f2e',
        '8db9014c2fc4ea64e9e53af074939fdba50d5b752bcff730302160724b4a709a',
    ),
    'combat-freeze-bots-def': (
        'adb3ee3f0a4f87fdaefdc6302781ec6d4a50e0b25523ec12dc4310f98ed9e7c3',
        '16928695afe4b60ee1f910d77cde83a632b33381f0bb9871d6d1ee2a9ed9c0b4',
    ),
    'combat-freeze-bots-default': (
        '77ab9339d6908549182fcade7138210c24646134231d78821b18a117bfcb20fa',
        '563a84bc3bbb9f504bb9104dd3d2c10d80bb27962c6e59512648194ff3fbe9bc',
    ),
    'lan-party-host-state': (
        'ba6aa94a7bc0121cc7a1f39de87d1a939c980632775b8618051a4b05b9b0a5d9',
        '074efc9ac5bca48c43be79dbc7a08e7e493c9e9b2e6ed7b0299707a6c37a3fd8',
    ),
    'lan-reset-vm-state': (
        'fb09b6c1b9f56ec26e62e4a25f4a183048aa072c1d0d583dea4829e7f74f9e8c',
        '5a9679a00f1d62a8b53656b31f6eb74f74df79282ae7657daec3e5aff034ea20',
    ),
    'android10-exception-probe': (
        '1854d9258c618717c6573d49c8dceab8f8cc783797013b361723ad9d57a86a6c',
        'f4ff4d7cf32848aa59090ce08fbcee0b6ea30d67dc4df9661bb0007a35911a04',
    ),
    'lan-state-party-signals': (
        '4e7e9b3aa05ab094c24d4ab84e82873217a56a338733bc1ac6e0cc3cca004e63',
        'b4f724b17c5154dd18240fabdf38935271570dde742f2d62abeb584ca83eeac0',
    ),
}


PATCH_FIELDS = frozenset(('id', 'reason', 'evidence'))
EVIDENCE_FIELDS = frozenset(('source', 'before', 'after'))


def _sha(text):
    return hashlib.sha256(text.encode('utf-8')).hexdigest()


def load(path=REGISTRY_PATH):
    """读并校验 registry；只读文件，不缓存。返回 tuple[patch]。"""
    try:
        with open(path, encoding='utf-8') as f:
            data = json.load(f)
    except OSError as e:
        raise PatchError('读不到补丁 registry: %s (%s)' % (path, e))
    except ValueError as e:
        raise PatchError('补丁 registry 不是合法 JSON: %s (%s)' % (path, e))
    return _validate(data, path)


def _validate(data, path):
    where = path
    if not isinstance(data, dict) or data.get('schema') != 1:
        raise PatchError('%s: schema 必须是 1' % where)
    raw = data.get('patches')
    if not isinstance(raw, list) or not raw:
        raise PatchError('%s: patches 必须是非空数组' % where)
    out = []
    seen = set()
    for i, p in enumerate(raw):
        at = '%s patches[%d]' % (where, i)
        if not isinstance(p, dict) or set(p) != PATCH_FIELDS:
            raise PatchError('%s: 字段必须正好是 %s' % (at, sorted(PATCH_FIELDS)))
        pid = p['id']
        if not isinstance(pid, str) or not pid:
            raise PatchError('%s: id 必须是非空字符串' % at)
        if pid in seen:
            raise PatchError('%s: id 重复: %s' % (at, pid))
        if pid not in REVIEWED:
            raise PatchError('%s: 未复核的 patch id %r（先在 tools/harness_patches.py 的 REVIEWED 登记）' % (at, pid))
        reason = p['reason']
        if not isinstance(reason, str) or not reason.strip():
            raise PatchError('%s: reason 必须是非空字符串' % at)
        ev = p['evidence']
        if not isinstance(ev, dict) or set(ev) != EVIDENCE_FIELDS:
            raise PatchError('%s: evidence 字段必须正好是 %s' % (at, sorted(EVIDENCE_FIELDS)))
        for key in ('source', 'before', 'after'):
            if not isinstance(ev[key], str) or not ev[key]:
                raise PatchError('%s: evidence.%s 必须是非空字符串' % (at, key))
        before, after = ev['before'], ev['after']
        if before == after:
            raise PatchError('%s: before 与 after 相同' % at)
        if before in after or after in before:
            raise PatchError('%s: before/after 互为子串，替换会失去边界' % at)
        bsha, asha = REVIEWED[pid]
        if _sha(before) != bsha or _sha(after) != asha:
            raise PatchError('%s: before/after 摘要与 REVIEWED 不符（before %s / after %s）'
                             % (at, _sha(before)[:16], _sha(after)[:16]))
        out.append({'id': pid, 'reason': reason,
                    'evidence': {'source': ev['source'], 'before': before, 'after': after}})
        seen.add(pid)
    # 跨补丁不得互相包含，否则 apply/restore 的先后顺序会改变结果。
    for i in range(len(out)):
        for j in range(i + 1, len(out)):
            ei, ej = out[i]['evidence'], out[j]['evidence']
            for ta in (ei['before'], ei['after']):
                for tb in (ej['before'], ej['after']):
                    if ta in tb or tb in ta:
                        raise PatchError('patch %s 与 %s 的文本互相包含' % (out[i]['id'], out[j]['id']))
    return tuple(out)


# registry 只读一次；之后 apply/restore 只拿这份常量，不碰磁盘。
PATCHES = load()


def ids(patches=PATCHES):
    """按 registry 顺序返回 patch id。"""
    return [p['id'] for p in patches]


def describe(patches=PATCHES):
    """给 manifest 用的摘要：id / reason / source / before/after 的 sha256 与字符数。"""
    out = []
    for p in patches:
        ev = p['evidence']
        out.append({'id': p['id'], 'reason': p['reason'], 'source': ev['source'],
                    'before_sha256': _sha(ev['before']), 'after_sha256': _sha(ev['after']),
                    'before_chars': len(ev['before']), 'after_chars': len(ev['after'])})
    return out


def _scan(text, patch):
    ev = patch['evidence']
    return text.count(ev['before']), text.count(ev['after'])


def apply(js, patches=PATCHES):
    """before -> after，逐字节精确；已打过则原样返回。任何不确定状态都抛 PatchError。"""
    out = js
    for p in patches:
        before, after = p['evidence']['before'], p['evidence']['after']
        pid = p['id']
        nb, na = _scan(out, p)
        if nb == 0:
            if na == 1:
                continue                 # 已打过：幂等
            if na == 0:
                raise PatchError('%s: before 与 after 都不存在（未打补丁或基线文本已漂移）' % pid)
            raise PatchError('%s: after 出现 %d 次（期望 1），拒绝在污染文本上继续' % (pid, na))
        if nb != 1:
            raise PatchError('%s: before 出现 %d 次（期望 1）' % (pid, nb))
        if na:
            raise PatchError('%s: before 与 after 同时存在（半打/污染）' % pid)
        out = out.replace(before, after, 1)
    return out


def restore(js, patches=PATCHES):
    """after -> before，逐字节还原；已经是 before 则原样返回。用来证明受控区域之外不变。"""
    out = js
    for p in reversed(tuple(patches)):
        before, after = p['evidence']['before'], p['evidence']['after']
        pid = p['id']
        nb, na = _scan(out, p)
        if na == 0:
            if nb == 1:
                continue                 # 未打过 / 已还原：幂等
            if nb == 0:
                raise PatchError('%s: after 与 before 都不存在（无法还原）' % pid)
            raise PatchError('%s: before 出现 %d 次（期望 1）' % (pid, nb))
        if na != 1:
            raise PatchError('%s: after 出现 %d 次（期望 1）' % (pid, na))
        if nb:
            raise PatchError('%s: before 与 after 同时存在（半还原/污染）' % pid)
        out = out.replace(after, before, 1)
    return out
