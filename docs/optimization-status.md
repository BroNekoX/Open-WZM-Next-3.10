# 性能优化现状与下一轮计划

> 最后更新：v4.3（本地对局页原生化）之后

## 1. 已经量到的事实

### 1.1 瓶颈在 GPU，不在 CPU

| 场景 | FPS | 均帧 | p95 | GPU busy | 整机 CPU |
|---|---|---|---|---|---|
| 大厅 | 30 | 33 ms | 36–41 ms | 78–82% | 125–138 ticks/s |
| 对局（原样） | 37 | 27 ms | 38 ms | ~99% | 243 ticks/s |

CPU 只用 2.4 核（8 核），**把 CPU 优化到零也不会涨帧**；GPU 常年 99%。

### 1.2 每帧下发的 Vulkan 命令（实测，非估算）

| 每帧 | 数量 |
|---|---|
| `vkCmdBindPipeline` | ~400（对 ~450 次 draw，几乎 1:1，说明几乎没做状态排序） |
| draw（indexed + indirect） | ~450 |
| `vkCmdDispatch`（计算） | ~120 |
| `vkCmdBeginRenderPass` | ~31 |

Adreno 是 TBDR，**31 个 render pass = 31 次 tile 写回**，这是带宽上的大头。

### 1.3 延迟管线可用的杠杆（A/B 实测）

| 配置 | FPS | 均帧 | p95 | 卡顿帧 |
|---|---|---|---|---|
| 原样 | 37 | 27 ms | 38 ms | 27/145 |
| 渲染缩放 60% | 44 | 23 ms | 32 ms | 6/130 |
| + 阴影关 | 47 | 21 ms | 29 ms | 3/130 |

渲染缩放走的是渲染器内部接口（JS 侧 `labApplyRenderPct`），不是 dvar。

### 1.4 已经排除的路

- **VRS（可变着色率）**：驱动不支持。实测
  `vkGetDeviceProcAddr(dev,'vkCmdSetFragmentShadingRateKHR') = 0x0`，
  而 `vkCmdDrawIndexed` / `vkCmdBeginRenderPass` 都能拿到 0x733f… 的真实指针。
  注意：引擎的 `VkDeviceCreateInfo` 里**列了**这个扩展名，但驱动不提供命令，属于「声明了不给实现」。
- **直接改 shader**：asset pack 里没有任何 shader 文件（2605 个 `.shard` 加密分片 + manifest），
  没有明文可反编译，且分片按内容 xxh64 寻址，改不回去。
- **改混淆过的引擎代码**：控制流混淆（假原子序列 / PIC 假跳转 / 恒定式掩盖），盲改必崩。

### 1.5 我们自己的开销（已修）

诊断钩子（数 draw/bind/pass/dispatch）每帧要过 ~1000 次 Interceptor。
默认关掉后整机 CPU **179 → 125–138 ticks/s（-23~30%）**。
现在这些钩子都在 `globalThis.labDiag` 后面，发布版一个都不挂，只留每帧 1 次的 present 钩子。

## 2. 已经实现但还没跑通的东西

### pass 级 GPU 计时（`labGpu`）

- 已能：向 device 取 `vkCreateQueryPool / vkCmdResetQueryPool / vkCmdWriteTimestamp / vkGetQueryPoolResults`
  （引擎自己不用 query pool，必须自己用 `vkGetDeviceProcAddr` 要指针）；
  双 query pool 交替创建成功；时间戳按 render pass 边界写入（`idx` 会增长）。
- 未通：回读。直读会把渲染线程卡死（已改用 `VK_QUERY_RESULT_WITH_AVAILABILITY_BIT` 避免阻塞），
  但 `frames` 仍为 0 —— 回读与 present 的时序还没对齐。
- 关键代码位置：`tools/make_d42.py` 的 `labGpuInit / labGpuFrameStart / labGpuFrameEnd`。
- **默认关闭**，不影响正常游戏。

## 3. 下一轮要做的事（按优先级）

1. **修好 pass 计时回读**：拿到「31 个 pass 各自多少 ms」的真实分解。
   思路：pool 用 A/B 交替，读「上一帧」那个 pool（不是当前正在录的），
   只在 availability=1 时取值，取不到就跳过这一帧。
2. **按分解找可砍的 pass**：优先看阴影 pass 能否隔帧更新（静态光源不需要每帧重画）、
   重复的 compute dispatch 能否合并。
3. **管线绑定去重**：实测 414167 次 bind 里有 51098 次是连续重复绑定同一管线（12.3%），
   命中率不算高，优先级低于 1、2。
4. **画质侧**：`labApplyRenderPct` 已接到页面「渲染缩放」行，配合阴影开关做「性能/画质」两档，
   每一档都要用 `labFT` 的 avg/p95/jank 对比后再定。

## 4. 复现方式

```bash
# 构建（5 分钟）
python tools/make_d42.py
python tools/repack_harness.py release/v4.1/WZM3.10-Next-CN-v4.1b.apks \
    src/d42/lab_startup.js release/v4.2/WZM3.10-Next-CN-v4.2.apks
python tools/lab.py install release/v4.2/WZM3.10-Next-CN-v4.2.apks

# 读数
python tools/lab.py status
python tools/lab.py code "return JSON.stringify(globalThis.labFT)"
bash tools/perf.sh 8
```

> adb 的坑：必须把 TEMP/TMP 设成 **Windows 反斜杠路径**，否则 adb server 起不来
> （`main.cpp:54 cannot open ...adb.log: Permission denied`）。见 `work/tmp/adbenv.sh`。
