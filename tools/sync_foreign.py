# -*- coding: utf-8 -*-
"""同步 Warzone-Mobile-Recompiled 的老外 bundle，不改 Next 正式源码。

常用流程：
    python tools/sync_foreign.py --stage
    python tools/foreign_variant.py build
    python tools/foreign_variant.py stage

--stage 只更新公开仓库的 updates/nexter/foreign/source.json 和 source/ 下的 bundle。
它不提交、不推送，也不改 src/lua、src/js、src/native 或 Next 的正式分包。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import sys
import tempfile
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FOREIGN_REPO = ROOT / "ref" / "openwzm" / "Open-WZM-Next-3.10" / "updates" / "nexter" / "foreign"
LOCAL_THIRDPARTY = ROOT / "ref" / "thirdparty" / "otherwzm"
OFFICIAL_INDEX = "https://github.com/Warzone-Mobile-Recompiled/wzm-releases/releases/download/android/mod.json"
PROXY_INDEX = "https://gh-proxy.com/" + OFFICIAL_INDEX
MAX_INDEX = 8192
MAX_BUNDLE = 16 * 1024 * 1024
NAME = re.compile(r"wzm_bundle_[0-9]{12}\.json")


def read_url(url: str, limit: int) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": "WZM-Nexter-sync/1", "Accept-Encoding": "identity"})
    with urllib.request.urlopen(request, timeout=25) as response:
        if response.status != 200:
            raise RuntimeError(f"HTTP {response.status}")
        data = response.read(limit + 1)
    if len(data) > limit:
        raise RuntimeError(f"响应超过 {limit} 字节")
    return data


def load_index(path: Path | None) -> dict:
    if path:
        data = path.read_bytes()
    else:
        errors = []
        for url in (PROXY_INDEX, OFFICIAL_INDEX):
            try:
                data = read_url(url, MAX_INDEX)
                break
            except Exception as exc:  # pragma: no cover - network is an operator concern
                errors.append(f"{url}: {exc}")
        else:
            raise RuntimeError("无法获取官方 mod.json：" + "；".join(errors))
    if len(data) > MAX_INDEX:
        raise RuntimeError("mod.json 过大")
    doc = json.loads(data.decode("utf-8"))
    if type(doc.get("api")) is not int or doc["api"] != 1:
        raise RuntimeError("不支持的 mod.json api")
    bundle = doc.get("bundle")
    if (not isinstance(bundle, str) or not NAME.fullmatch(bundle) or
            type(doc.get("build")) is not int or bundle != f"wzm_bundle_{doc['build']}.json"):
        raise RuntimeError("bundle 文件名无效")
    size = doc.get("size")
    if type(size) is not int or not 0 < size <= MAX_BUNDLE:
        raise RuntimeError("bundle 大小无效")
    digest = doc.get("sha256")
    if not isinstance(digest, str) or not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise RuntimeError("bundle SHA-256 无效")
    return doc


def load_bundle(index: dict, path: Path | None) -> bytes:
    if path:
        data = path.read_bytes()
    else:
        errors = []
        for url in (
            PROXY_INDEX.rsplit("/", 1)[0] + "/" + index["bundle"],
            OFFICIAL_INDEX.rsplit("/", 1)[0] + "/" + index["bundle"],
        ):
            try:
                data = read_url(url, int(index["size"]))
                break
            except Exception as exc:  # pragma: no cover
                errors.append(f"{url}: {exc}")
        else:
            raise RuntimeError("无法获取 bundle：" + "；".join(errors))
    if len(data) != index["size"]:
        raise RuntimeError("bundle 大小与 mod.json 不一致")
    if hashlib.sha256(data).hexdigest() != index["sha256"]:
        raise RuntimeError("bundle SHA-256 与 mod.json 不一致")
    bundle = json.loads(data.decode("utf-8"))
    required = ("js", "defaultLua", "gfx", "launcher")
    if type(bundle.get("api")) is not int or bundle["api"] != 1 or type(bundle.get("build")) is not int or bundle["build"] != index["build"]:
        raise RuntimeError("bundle 版本或 api 不一致")
    if any(not isinstance(bundle.get(k), str) or not bundle[k].strip() for k in required) or not isinstance(bundle.get("keys"), list):
        raise RuntimeError("bundle 缺少必需字段")
    return data


def atomic_write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=path.name + ".", delete=False) as temp:
        temp.write(data)
        temp.flush()
        os.fsync(temp.fileno())
        temp_name = Path(temp.name)
    os.replace(temp_name, path)


def stage(index: dict, bundle: bytes) -> None:
    index = dict(index)
    index["path"] = f"source/{index['bundle']}"
    index["mirror"] = "BroNekoX/Open-WZM-Next-3.10"
    atomic_write(FOREIGN_REPO / "source" / index["bundle"], bundle)
    atomic_write(FOREIGN_REPO / "source.json", (json.dumps(index, ensure_ascii=True, indent=2) + "\n").encode("utf-8"))
    print(f"[foreign-sync] {index['build']} {index['bundle']} {len(bundle):,} B")
    print(f"[foreign-sync] 已暂存：{FOREIGN_REPO}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", action="store_true", help="写入公开仓库的 foreign/source.json 和 source/")
    parser.add_argument("--index", type=Path, help="离线 mod.json；不指定则从官方源获取")
    parser.add_argument("--bundle", type=Path, help="离线 bundle；不指定则从官方 release 获取")
    args = parser.parse_args()
    if not args.stage:
        parser.error("需要 --stage；本脚本不会默认改文件")
    index = load_index(args.index)
    bundle = load_bundle(index, args.bundle)
    stage(index, bundle)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
