#!/bin/bash
# 用 SurfaceFlinger 的帧时间戳算实时 FPS / 卡顿。不依赖任何注入。
# 旧版把「未上屏」的占位行（INT64_MAX）也算进统计，p99 会出现 9.2e18 ms、
# avg 变成天文数字。按 AOSP 语义过滤：第 1 行是刷新周期，之后每行
# desiredPresent / actualPresent / frameReady，未上屏的行是 INT64_MAX。
A=./work/tools/platform-tools/adb.exe
S="$A -s ${SERIAL:-6058fbe3} shell"
LAYER=$($S "dumpsys SurfaceFlinger --list" 2>/dev/null | grep -m1 'SurfaceView\[' | sed 's/RequestedLayerState{//; s/ .*//')
if [ -z "$LAYER" ]; then echo "no layer"; exit 1; fi
$S "dumpsys SurfaceFlinger --latency '$LAYER'" 2>/dev/null | python -c "
import sys
MAX=2**62
rows=[]
for ln in sys.stdin:
    p=ln.split()
    if len(p)!=3: continue
    try: a,b,c=int(p[0]),int(p[1]),int(p[2])
    except ValueError: continue
    if a<=0 or b<=0 or c<=0: continue
    if a>=MAX or b>=MAX or c>=MAX: continue
    if b>a: rows.append((a,b))
rows.sort()
if len(rows)<10:
    print('samples',len(rows)); raise SystemExit
dt=[(rows[i+1][1]-rows[i][1])/1e6 for i in range(len(rows)-1)]
dt=[d for d in dt if 0<d<500]
if not dt:
    print('no valid deltas'); raise SystemExit
dt.sort(); n=len(dt); avg=sum(dt)/n
print('frames=%d  avg=%.2f ms  ~%.1f fps  p50=%.2f  p90=%.2f  p99=%.2f  jank(>33.4ms)=%d'%(
 n,avg,1000.0/avg,dt[n//2],dt[int(n*0.9)],dt[int(n*0.99)],sum(1 for d in dt if d>33.4)))
"
