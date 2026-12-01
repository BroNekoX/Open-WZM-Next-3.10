#!/bin/bash
# 采样 GPU 占用 + 游戏关键线程的 CPU 时间（不注入、不用 hook）。
# 用法: bash work/perf.sh [秒数]
# 环境变量: ADB（默认自带 platform-tools）、SERIAL（多设备时指定）
set -u
cd "$(dirname "$0")/.." 2>/dev/null || true
ADB=${ADB:-./work/tools/platform-tools/adb.exe}
[ -x "$ADB" ] || ADB=${ADB:-adb}
SER=""
[ -n "${SERIAL:-}" ] && SER="-s ${SERIAL}"
S="$ADB $SER shell"
PKG=${PKG:-com.activision.callofduty.wzm310x}
N=${1:-10}
mkdir -p work/tmp
PID=$($S "pidof $PKG" | tr -d '\r')
[ -z "$PID" ] && { echo "game not running"; exit 1; }
echo "pid=$PID  window=${N}s"
$S "for i in \$(seq 1 $N); do cat /sys/class/kgsl/kgsl-3d0/gpubusy; echo ---; sleep 1; done" > work/tmp/gpu.raw 2>/dev/null
python - <<'PY'
rows=[]
for ln in open('work/tmp/gpu.raw'):
    p=ln.split()
    if len(p)==2 and p[0].isdigit():
        b,t=int(p[0]),int(p[1])
        if t>0: rows.append(100.0*b/t)
if rows:
    rows.sort()
    print('gpu busy: avg %.1f%%  p50 %.1f%%  max %.1f%%  n=%d'%(sum(rows)/len(rows),rows[len(rows)//2],rows[-1],len(rows)))
PY
$S "for i in \$(seq 1 $N); do cat /proc/$PID/task/*/stat 2>/dev/null | awk '{print \$1,\$2,\$14,\$15}' ; echo ---; sleep 1; done" > work/tmp/cpu.raw 2>/dev/null
python - <<'PY'
snaps=[];cur={}
for ln in open('work/tmp/cpu.raw'):
    ln=ln.strip()
    if ln=='---':
        if cur: snaps.append(cur); cur={}
        continue
    p=ln.split()
    if len(p)>=4:
        try: cur[p[0]]=(p[1],int(p[2])+int(p[3]))
        except: pass
if len(snaps)>=2:
    a,b=snaps[0],snaps[-1]
    d=[]
    for tid,(name,t) in b.items():
        if tid in a:
            dt=t-a[tid][1]
            if dt>0: d.append((dt,name))
    d.sort(reverse=True)
    total=sum(x[0] for x in d)
    print('cpu ticks/s total %.0f  (=%.0f%% of one core)'%(total/(len(snaps)-1),100.0*total/(len(snaps)-1)))
    for dt,name in d[:6]:
        print('   %-16s %d ticks/s'%(name[:16],dt//(len(snaps)-1) if (len(snaps)-1) else dt))
PY
