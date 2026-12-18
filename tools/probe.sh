#!/usr/bin/env bash
# 诊断通道：写 cmd.json + setprop 触发，取回 out.json。
# 用法：work/probe.sh <id> <lua-file>
# 环境变量: ADB（默认 PATH 里的 adb）、SERIAL（多设备时指定）
set -u
cd "$(dirname "$0")/.."
ADB=${ADB:-adb}
SER=""
[ -n "${SERIAL:-}" ] && SER="-s ${SERIAL}"
PKG=${PKG:-com.activision.callofduty.wzm310x}
MEDIA=/sdcard/Android/media/$PKG
mkdir -p work/tmp

ID=$1; LUA=$2
python - "$ID" "$LUA" <<'PY'
import io, json, sys
cmd_id, lua_path = sys.argv[1], sys.argv[2]
io.open('work/tmp/cmd.json','w',encoding='utf-8').write(
    json.dumps({'id': cmd_id, 'lua': io.open(lua_path, encoding='utf-8').read()}))
PY
"$ADB" $SER shell rm -f "$MEDIA/out.json"
"$ADB" $SER push work/tmp/cmd.json "$MEDIA/cmd.json" >/dev/null 2>&1
"$ADB" $SER shell setprop debug.wzm.cmd "$ID"
sleep 16
"$ADB" $SER pull "$MEDIA/out.json" work/tmp/out.json >/dev/null 2>&1
python -c "import json,io;d=json.load(io.open('work/tmp/out.json',encoding='utf-8'));print(d.get('result') or d.get('error'))"
