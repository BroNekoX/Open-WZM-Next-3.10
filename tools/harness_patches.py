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
        '1a16fafa38c2764fb79c731259a2f3cd630e16c30b9fd4353ba75cbea7782e78',

    ),
    'boot-retry-reset-counters': (
        'e261f8654502c19505ed0079ff6a4396af040bceb018d1a52af6eb2329a1a639',
        '00d891a71ce768a20141873356df73c8e5ddbcecabb833a7253a5eceb632dec1',
    ),
    'pump-lost-reset-vm': (
        '6b3ad9e43f30a94ceca77c7e85f6d20c867135d9d68b0fcb630b2bba6a5f9833',
        '605525bff075fdd765ce05e0de0f1cb2e603fc3bea1a7e19ec07e157ce16dba8',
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
        'fae18b7eb427de8aefaf522a6c25062b813c0c0618b29e6c8f933192af3df7f4',
    ),
    'lan-reset-vm-state': (
        'fb09b6c1b9f56ec26e62e4a25f4a183048aa072c1d0d583dea4829e7f74f9e8c',
        '3e9b7f30d57fed7e21eda81c01de3d753bf4db27875a24784477bf9962bd916f',
    ),
    'android10-exception-probe': (
        '1854d9258c618717c6573d49c8dceab8f8cc783797013b361723ad9d57a86a6c',
        'f4ff4d7cf32848aa59090ce08fbcee0b6ea30d67dc4df9661bb0007a35911a04',
    ),
    'br-difficulty-normalize': (
        'cde8e29aba9d4307f93f4d048d9ca12b25c440a3ea423d8fd581ed75538f8f06',
        '67bb188ebbd2325306b8ccac0166ca96bb8d4b6bb7ae34db065dcd84e7390735',
    ),
    'br-difficulty-lua': (
        '5b794b9eb2d584929469ae46046fc99c5c930a77dbd472e8e5739bdaeb37f3d9',
        '4d0eabf4d27b56aba143dd0684508a7876d42c793c0e73d293bb90c867d377cd',
    ),
    'br-96-squads': (
        'cc7716614e6e1d045eb74ab164da721534aca4766a3f1dce1565227105e904ba',
        '9a2c4a60a98ec9e98bd89497241a1b09b89da48639a6612a318457dd9925a94e',
    ),
    'lan-request-state': (
        '552048fe3f18c1ce59ac2f0b2d4b079d498e3bdf73432d6298b3929f39ac7095',
        '74f2455c0a9de7dccb9451974956f48d733dc7eba579cf5dc7df2a85961022f4',
    ),
    'lan-state-party-signals': (
        '87b3ca6262684ef165683d569ecf83ae0ea82e1e21f111e56ec57b6d33e3068f',
        '206f1a313ae21cfd76e5d58ff3e6906446a65199ca087fbddaca899d2f264c01',
    ),
    'pump-frame-owner': (
        '51fbd61e7cfb399fd9523d1ca18c24aa888aa4bb88dbe4915f1fe5fd277cda7a',
        'e31e29c5f137543fd7b1c1b783ef34f822f386682058208f833b15c7fd7d32df',
    ),
    'pump-remove-pcall-hook': (
        'b0d7505b70d6f06c7d40c1e8cf81b0f83b1d39cad31df31605e9271f68e9d737',
        '0e7ee3b28bc58a64ce39ca89c459160ca3d8a6890b647c39afa37e9bb55c0939',
    ),

    'lan-search-full-reset': (
        'b471b1eea19bfc8c91d3e18885f04270c6bdf147666d77bf71c0388b2f9be929',
        'c93271cc5b4ed079990690f01e14b0685dae677cc3fe6d2f592cbf61338b57f6',
    ),
    'lan-join-inline-clean-record-check': (
        'ea032250941e03381de167789b6837e5faa3c2727db71895603e0f125b6772f8',
        'c9cf968e7cda6d8fa3f1400946298cc4c65e189723a753ba0edeefbb069fe9b4',
    ),
    'lan-join-drop-dead-retry': (
        '8d6a823d5cb52dfb7b326a691f602ff1b55a5ba4944372043f3da6e5108dc686',
        '89307943be50c14e4fcf900c825bbd10cacb1692cd24c45bbac01e2f862786d6',
    ),
    'settings-valid-primary': (
        'd795558e0ed8948f2f802d44be6e7e094d8974e849f815ae72005dfdb270fe0c',
        'ceb606263291ffd66ec67967f114da2a96ce5211e81fe8ed3f44d5a8cee11149',
    ),
    'settings-verified-commit': (
        '36ed5b97c39ea60977c4b049bc946d9dba314287e68d4d38dab6859b96f12981',
        'b501cb5116e5d34d9cb3dc7734a188022ee9885583d2a86c09992ed2b745d5f8',
    ),
    'pump-frame-delay': (
        '308bafc90f2f3eb193de2339a23444aca2710f54ff628d24df9619a7815043da',
        'cdfa6711896dfbfcc3ebd765ce88dd68765d0af8c8f358f2deca099ffd91d359',
    ),
    'pump-ready-delay': (
        'ee3896a35e1255db0da4b68fe2be7782b54bef4fba4ad71080f4bb26282ee3d4',
        '2e2f7e3817909447ecfd3af4b420491f55679dff1d494aeba25534401c582c51',
    ),
    'pump-boot-compile': (
        '96038e97f099ce29493a241f02976f3ff842771f986d1a2682f93059313705cb',
        '03984d22646305e07866d7025f017419dac70d018c673b2cd19c16d9b7108547',
    ),
    'pump-ui-source': (
        '2d10be14d5e4224260d16057b8f5c0057f1c86fe47d129715f6bfcc87f106f83',
        'e7d851398cc1d89f807b168ef55bfb32645fec89a3a9b147dd499c222f902db9',
    ),
    'pump-page-argument': (
        'acb68ccdc93b17c4ca92695310b2fe450603b940764640e84df17a884dfb4038',
        '59ac113e4b398499acd683e241974677141b5b1c8e3785aca6eb4f4a94b27e79',
    ),
    'crash-export-complete': (
        'dd825e5c5b7c45cf5cc3c34ab1f2ffc68d6359b6e9db384500929f700533c3b6',
        '011c32da478f7c75b8a45b51e268247ce2a1dcbe201c7e0fe113908c655edfd3',
    ),
    'pump-error-context': (
        'f53fc79dee04d549b9760b443cc7ba496d76179f520ccc5e0d5448a6eea1eeb8',
        'edc11c84fab7488f3007f6343336fc4413f9aba5aa9b0dd112efea63d424b113',
    ),
    'diagnostic-process-sample': (
        '8f1fe08ae9215861380e0ec2c390bc69a11dedc11d91bacf80163f3e270fd33a',
        'd0dc35843d38bbcd3b018c3e50ece9bfb50a5dbb5353443aae242d0f86b00a95',
    ),
    'diagnostic-memory-tick': (
        '22a20e17bddab923bb7a631af5952cd47c9e656cd9a04b7101a3d566c4288d56',
        '4f43dc501dc9f26f9f7b90d4e1e16646f93d1459d7d38e4cf7a7c8bfddb16a2c',
    ),
    'crash-export-first-line': (
        'd56f97ee1c44b39f9f60a78e8daa661bfd86ca16343e002c1f7d6eae618519ea',
        '5a55eb45486929eacbe56d80387b16faecf6991afb18fec27af5ce483c1ce6dc',
    ),
    'texture-native-state': (
        '17f758638d3c812ad31cbda97d5a76aa3701316159661ec87cac0f891a379ef4',
        'ba189f07c4b46a4ee3e0a15c791176e69cd1f606baaad492e752f9f80f3cdf8f',
    ),
    'texture-native-listener': (
        '7e5e209d6c15857e76a83534b360f1f05aadc7570372f525d8d3a8d1d43dac0e',
        '5c606769031b6887fd61098b10f6fbc32b28ff9e15387c3b416340f1cf83b256',
    ),
    'diagnostic-exit-stage': (
        'cd834ff8f2dc681f09e10dc1ff84b2f897e37eafad6bd9fd68c5bccecf7c6335',
        'cb929defd23f2834598fd882cc610342fa2dbc649f9316bac11b399a15210188',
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
