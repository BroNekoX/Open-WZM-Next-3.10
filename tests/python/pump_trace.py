# -*- coding: utf-8 -*-
"""跑 tests/data/pump_engine.lua 的假引擎，把轨迹/计数打成 JSON。

为什么不由 node 直接跑：chunk 是 Lua 5.1 源，node 里没有 Lua 运行时。项目已有的离线
Lua 执行器就是 lupa（tests/lua/test_contract.py 用它编译引导体），这里复用它。
JS 侧（tests/js/pump_behaviour_test.js）负责驱动、假 File 落盘和断言。

    python tests/python/pump_trace.py --engine tests/data/pump_engine.lua chunk1.lua chunk2.lua

stdout 只输出一个 JSON 对象：
    {"results":[{"trace":[…],"pairs":N,"concat":M,"tickError":"","lastErr":""}]}
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))


def _table_to_list(t):
    out = []
    i = 1
    while True:
        v = t[i]
        if v is None:
            break
        out.append(v)
        i += 1
    return out


def run_one(engine_src, chunk_src):
    import lupa
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(engine_src)
    run = lua.globals().pump_run
    res = run(chunk_src)
    return {
        'trace': _table_to_list(res['trace']),
        'pairs': int(res['pairs']),
        'concat': int(res['concat']),
        # 泵内分配（pairs + table.concat 调用数）：total / 单拍峰值 / 泵调用次数。
        'pumpTotal': int(res['pumpTotal']),
        'pumpMax': int(res['pumpMax']),
        'pumps': int(res['pumps']),
        'tickError': str(res['tickError']),
        'lastErr': str(res['lastErr']),
        # 设置按钮（StoreButton）的绑定结果：验证 findById 走通兄弟链、文字写进去了。
        'storeLabel': str(res['storeLabel']),
        'storeBound': bool(res['storeBound']),
    }


def main(argv):
    if len(argv) < 4 or argv[1] != '--engine':
        print('usage: pump_trace.py --engine <engine.lua> <chunk.lua>...', file=sys.stderr)
        return 2
    with open(argv[2], encoding='utf-8') as f:
        engine_src = f.read()
    results = []
    for path in argv[3:]:
        with open(path, encoding='utf-8') as f:
            chunk_src = f.read()
        results.append(run_one(engine_src, chunk_src))
    json.dump({'results': results}, sys.stdout, ensure_ascii=False)
    return 0


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main(sys.argv))
