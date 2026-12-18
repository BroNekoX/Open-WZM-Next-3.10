# GPU-PASSES · 对局内 26 个 render pass 的实测账单

> 证据等级（AGENTS.md §5）：**runtime** = 真机对局中 GPU timestamp query 实测（128 帧，
> OnePlus 9 / Adreno 660，`timestampPeriod=52.083332ns`）；**hypothesis** = 由分辨率、draw/bind 数
> 推断的用途，尚未按 shader/创建调用栈确认。代码完全不依赖本文的 hypothesis。

## 1. 测量方法

- 在 `vkCmdBeginRenderPass`（进入前）和 `vkCmdEndRenderPass`（进入前）各写一次 timestamp；
  同一帧内 26 个 render pass 按执行顺序排成 p0..p25。完整命令缓冲 span 同时可测。
- 用 single frame 的 bind/draw 探针统计每 pass 每帧的 draw/pipeline-bind 调用数；
  另用 gap 探针统计两个 render pass 之间的 compute/copy/barrier 记录数。
- **读数必须**用 `VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WITH_AVAILABILITY_BIT`（=5），
  query 范围只取已提交的 `2*passCount`；不要用 WAIT、不要读未写入的索引（见 PITFALLS §23）。
- 时间换算：ticks × 52.083332ns；128 帧平均。

## 2. 总账（每帧，128 帧平均）

| 项 | ticks | 毫秒 | 占比 |
|---|---:|---:|---:|
| 26 个 render pass 自身（begin 前→end 前） | 169,977 | 8.853 ms | 100% |
| pass 之间的 GPU 时间（end→下一个 begin） | 68,792 | 3.583 ms | — |
| 第一帧 timestamp 到最后一个 timestamp 的 span | 238,769 | 12.436 ms | — |

60 fps 的帧预算 16.67 ms；render pass 之外还有 display/compositor 等，不在这两个数里。

## 3. 26 个 pass（按帧内顺序）

| pass | render area | 平均 GPU | 每帧 draw（探针） | 归类（hypothesis） |
|---:|---|---:|---:|---|
| p0 | 1024×1024 | 0.349 ms | ~26 | 阴影级联/阴影图 1 |
| p1 | 1024×1024 | 0.429 ms | ~28 | 阴影 2 |
| p2 | 1024×1024 | 0.182 ms | ~8 | 阴影 3（与 p0/p1 不同 render pass） |
| p3 | 928×416 | **1.259 ms** | ~12 | 全场景尺寸的 pass（深度预通道或主场景的前半） |
| p4 | 928×416 | 0.011 ms | ~2.7 | 缩小/后处理链 |
| p5 | 464×208 | 0.007 ms | ~1 | 缩小链 |
| p6 | 232×104 | 0.015 ms | ~1 | 缩小链 |
| p7 | 116×52 | 0.007 ms | ~1 | 缩小链 |
| p8 | 928×416 | **0.654 ms** | ~32 | 全场景尺寸的 pass（第二重场景/透明/后处理） |
| p9 | 928×416 | 0.014 ms | ~1 | 小型后处理 |
| p10 | 464×208 | 0.008 ms | ~1 | 缩小链 |
| p11 | 928×416 | 0.012 ms | ~1 | 小型后处理 |
| p12 | 232×104 | 0.008 ms | ~1 | 缩小链 |
| p13 | 928×416 | 0.009 ms | ~1 | 小型后处理 |
| p14 | 116×52 | 0.008 ms | ~1 | 缩小链 |
| p15 | 928×416 | 0.019 ms | ~6.9 | 小型后处理/UI |
| p16 | 64×32 | 0.016 ms | ~1 | 极小目标（曝光/直方图/字形等） |
| p17 | 928×416 | **0.347 ms** | ~5.9 | 场景相关 pass |
| p18 | 928×416 | **0.236 ms** | ~16.8 | 场景相关 pass |
| p19 | 928×416 | **3.686 ms** | **~126.8** | **最重**：每帧约 127 draw / 136 bind，形状像主场景几何/材质 pass |
| p20 | 928×416 | 0.013 ms | ~1 | 后处理/UI |
| p21 | 928×416 | 0.025 ms | ~1 | 后处理/UI |
| p22 | 928×416 | 0.012 ms | ~1 | 后处理/UI |
| p23 | 928×416 | 0.010 ms | ~7.5 | 后处理/UI |
| p24 | 928×416（121/128 帧） | 0.012 ms | 约 135（分配到最后一个 pass） | 与 p25 交替；另一形态见下 |
| p24' | 1856×832（7/128 帧） | 1.452 ms | — | 与 p25 同 rp handle，是同一最终 pass 的另一种排序 |
| p25 | 1856×832（121/128 帧） | **1.506 ms** | 约 135（与 p24 的绘制计数未完全分离） | 全分辨率最终 pass（UI/HUD 或最终合成） |

> draw/binds 探针的最后 2 个 pass 计数有归属不确定：最后全分辨率 pass 约 135 draw/帧、
> 约 30 pipeline bind/帧；p19 约 127 draw/帧、约 136 bind/帧（每 draw 几乎重新绑一条管线）。
> 因此 p19 不是“重复绑同一管线”的问题，重复管线绑定的去重（dupBinds 约 1.6/帧）对它帮助很小。

**结论（runtime）**：GPU 时间集中在 p19（41.6%）、p25/p24'（约 17%）、p3（14.2%）、p8（7.4%）；
这四个 pass 占 26 个 pass 总时间的 80%，阴影三个 pass 合计只有约 0.96 ms（10.8%）。
其余 20 个 pass 合计约 0.2 ms，优化它们没有意义。

## 4. pass 之间的隐藏 GPU 工作（gap）

128 帧平均 3.583 ms/帧（最大 8.9 ms 级别）耗在 pass 之间；按 gap 的下标聚合（gap j = p_j end→p_{j+1} begin）
最大的几段：

| gap | 平均 | 记录到的命令（每帧平均，wrapper 计数） |
|---:|---:|---|
| j16（p16→p17） | **0.749 ms** | ~14.8 direct dispatch + ~8.9 dispatchIndirect + ~25.7 fill（绝大多数是已丢弃的 breadcrumb）+ ~16.8 barrier |
| j2（p2→p3） | **0.518 ms** | ~15.8 direct dispatch + ~8.9 dispatchIndirect + ~16.8 barrier |
| j20 | 0.327 ms | 仅 ~1 fill + ~1 barrier |
| j22 | 0.225 ms | 同类型（fill+barrier） |
| j17 | 0.223 ms | ~9.9 direct dispatch + ~11.9 dispatchIndirect + ~19.8 barrier |
| j7 | 0.221 ms | ~6.9 dispatch + ~4 dispatchIndirect + ~1 copyImageToBuffer + ~11.9 barrier |
| j24 | 0.191 ms | fill+barrier |
| j3 | 0.176 ms | ~2 direct dispatch + ~3 dispatchIndirect + ~2 barrier |
| j14 | 0.154 ms | ~3 dispatch + ~3 barrier |
| j9 | 0.143 ms | fill+barrier |
| j21 | 0.135 ms | fill+barrier |

两个最大的 gap（j2、j16）有 24~25 次 dispatch/帧和 17 次 barrier/帧，明显是计算管线；
`cs_update_msm_prepass*`（class 1）在 gap j1：每帧 1 direct + 1 indirect dispatch + 1 copyImage
（半速后平均只占 0.058 ms）——它不是主要矛盾。gap j16 / j2 的 shader 名还没拿到，是下一步目标。

## 5. 已排除/已确认的东西

- 所有 `vkCmdFillBuffer`（约 140 次/帧）几乎都是 breadcrumb，`crumbsDropped` 约 138 次/帧，已经由 gpu_batch 丢弃；
  没有 leftover 的普通 fill 可删。
- barrier 约 132 次/帧；**没有** 0 个 memory/buffer/image barrier 的纯空 barrier（11665 次采样里 zero=0），
  不能靠“删空 barrier”白拿。barrier 参数以 `memory=1, image=0/1/2/3/4/5/7/9/10/11/46` 为主，buffer barrier=0。
- 图形管线 entry point 名都是 `vs_main` / `ps_main`（对局中捕获到的 5 个新管线），
  只靠 pipeline entry name 不能区分 pass；需要创建调用栈/SPIR-V debug 名或按 render pass 创建点定位。
- 我们的同管线重复绑定去重只省掉约 1.6 次 bind/帧；p19 每 draw 基本都换管线，不能靠合并/re-bind 解决。

## 6. 下一步（按收益/风险）

1. **给 gap j16 / j2 的 compute 定位名字**（shader module debug 名 / pipeline 创建调用栈），
   再判断能不能合并 dispatch、减少 barrier 或对安全的子集做 half-rate；不要直接开 class 2（Adreno 660 上
   会整屏洋红/过曝，upstream + 本项目的既有结论）。
2. **p19（3.69 ms）**：先确认它是主场景还是某个后处理；若是主场景，只能从 shader 指令/管线状态或
   场景绘制列表下手，不能靠配置层。若是后处理，看能不能复用/合并目标。
3. **p3（1.26 ms）**：用 render pass 创建点/调用栈确认是否 depth prepass 或某个 effect；
   再决定能否和 p19 合并/省掉某个 pass（不允许降画质/删效果的前提下）。
4. **p25/p24'（1.5 ms，全分辨率）**：确认是否 HUD/UI 合成或最终放大；再评估 UI overdraw/scissor 优化。
5. 只有确实减少 GPU 工作或改进命令流才进默认逻辑；每条都要真机 A/B（GPU 忙、labPerf p50/p95、截图不变）。

## 7. 复现脚本（work/tmp，非交付物）

- pass 时间戳采样：用 `vkCmdBeginRenderPass`/`vkCmdEndRenderPass`/`vkQueuePresentKHR` 的引擎表槽位
  （0xdd61048 / 0xdd610f0 / 0xdd61460）安装 JS listener，读 query 时 flags=5；见 PITFALLS §23。
- 该探针在原实现里犯过两个错：把 `dataSize` 类型写成 pointer，以及读取 flags 漏了 64BIT/带 WAIT，
  导致一次阻塞读卡住 JS 桥（游戏本体不受影响，重启恢复）。

## 8. 2026-12-14 第二次对局复测（动态分辨率 + 部分 shader 名）

证据等级：下面的时间、draw/bind 数、compute pipeline 名、状态命令计数全部是 **runtime**
（当前对局内现场采集）；pass 角色仍是 **hypothesis**。

### 8.1 复测口径与总账

- 这次是另一张地图/另一局；引擎在新一局加载时把内部分辨率宽度在 **480~672 × 416** 之间
  动态伸缩（上一局稳定在 928×416），因此 pass 的 render area 每帧会变；pass 序号也会在
  25/26 之间摆动，最终全分辨率 pass 有时是 p24、有时是 p25。**比较必须按 render pass handle，
  不能按 p 下标。**
- 128 帧：pass 自身合计 avg **10.950 ms**（p50 10.904 / p95 11.860）；
  首尾 span avg **14.718 ms**（p50 14.740 / p95 15.810 / max 16.074）。
  这一局比上一局重（11 ms vs 8.85 ms pass 时间），帧预算 16.67 ms，GPU 余量很小。
- 重 pass（按 handle 聚合，128 帧）：

| render pass handle | 常见 p | avg 分辨率 | avg GPU | 每帧 draw / 一帧 bind |
|---|---|---|---:|---|
| 0xb400006bda234300 | p19 | 576×416 | **5.194 ms** | ~127 draw；一帧 164 bind / 130 条不同管线 |
| 0xb40000701395b300 | p3 | 576×416 | **1.462 ms** | 一帧 13 bind / 11 条不同管线 |
| 0xb400006be1e3db00 | p24/p25 | 1856×832 | **1.428 ms** | 一帧 33 bind / 9 条不同管线 |
| 0xb400006be377a300 | p8 | 576×416 | **1.114 ms** | 一帧 40 bind / 32 条不同管线 |
| 0xb400005bb4891100 | p0+p1 | 1024×1024 | 0.449 ms/pass | 是两张阴影图，合计约 0.90 ms |
| 0xb400006bda234100 | p17 | 576×416 | 0.230 ms | 一帧 6 bind / 6 条 |
| 0xb400007008b2a500 | p2 | 1024×1024 | 0.183 ms | — |
| 0xb400006bda234200 | p18 | 576×416 | 0.167 ms | 一帧 6 bind / 3 条 |
| 0xb400005bb50e7d00 | p16 | 64×32 | 0.075 ms | 很小 |

其余 pass 均 <0.04 ms。p3/p8/p19 用的图形管线集合**两两完全不相交**（一帧 bind 探针里
overlap = 0），所以它们不是重复渲染同一个场景；至少不是“可以简单丢掉一整个重复 pass”
的形态。

### 8.2 拿到的 compute shader 名字

新一局加载时捕获到的 compute pipeline（entry point 名就是可读的）：

| compute pipeline entry | 创建调用栈（libgame 偏移） |
|---|---|
| `opaque_classify_pass` | 0x18ab798 → 0x19699e4 → 0x18f0ce0 |
| `vis_buffer_prepass_classified_waveops64` | 0x18ab798 → 0x19699e4 → 0x18f1078 |
| `cluster_gen_tri_counts_classified` | 0x18ab798 → 0x19699e4 → 0x18f00c4 |

这解释了 gap 里的大量 compute：引擎是 GPU-driven + visibility buffer 渲染器，
每帧约 **5488 direct + 2632 indirect dispatch / 秒**（57~85 帧采样），
compute bind 约 **7952/秒**，barrier 约 133/帧。

但这 3 条只是**本局新创建的 pipeline**。同一采样窗口里实际被绑定过的 compute pipeline
有 **71 条**，其中只有这 3 条能叫出名字，另外 **68 条是在进程更早（启动期）建的**，
在运行期挂的 tracer 抓不到。p19 的 130 条图形管线里更有 39 条同样不在 tracer 里。
因此：**要判断 compute 里有没有可删/可合并的部分，需要一次启动期 tracer。**

### 8.3 其它排除项（runtime）

- 1 秒 / 57 帧采样：`vkCmdBindDescriptorSets` **25,863 次**（约 454 次/帧），
  逐调用比较 bindPoint/layout/firstSet/setCount/descriptor set handle/dynamic offset，
  **连续完全相同的 bind = 0**；所以“别再重复绑 descriptor”没有可省的部分。
- 同一秒：BindVertexBuffers 1653、BindIndexBuffer 1824、SetViewport 1516、SetScissor 1288、
  PushConstants 0。graphics draw 约 420 次/帧；图形管线 bind 约 347 次/帧，重复绑定只有约 1.6 次/帧。
- compute pipeline bind：7863 次里连续重复 1078 次（约 13.7%），约 18 次/帧；这是目前剩下的
  最干净的小优化（只省 driver/CPU 提交，不省 GPU 计算），收益远达不到“大幅”。
- 1 秒 / 每秒约 60 帧的线程采样：WZM_Main 59%、Thread-57 33%、Backend 33%、Worker0/1 各 33%，
  8 核整体 ~378% idle；不是 CPU 全核打满，但 GPU span 已接近帧预算。
- 图形管线 entry point 名仍是 `vs_main` / `ps_main`；shader module 只有 16 个能留下句柄，
  SPIR-V 里也只有这两个名字（已 strip），所以图形 shader 不能靠 entry name 认。
- 一帧的 pass 调用栈（vkCmdBeginRenderPass 调用者）和管线创建调用栈都落在通用 draw/pass
  执行器上，缺少效果名；它们能证明“场景 pass 执行器/绘制提交路径”，不能证明具体特效。

### 8.4 结论

1. GPU 的大头是 **p19 主场景材质/几何 pass**（约 5.2 ms）、p3/p8 两个同尺寸场景前置 pass
   （合计约 2.6 ms）、**1856×832 最终 UI/合成 pass**（约 1.4 ms）、阴影三图（约 1.1 ms）。
2. 这些 pass 的管线集合互不重合，draw 数/管线数也符合“真几何/真 UI”；没有发现可以整段
   丢掉的重复 pass。API 层已经拿掉的（breadcrumb fill、半速 MSM、管线去重、字形预缓存）
   之外，decoder/state/fill/barrier 里没有再明显可删的冗余命令。
3. 继续无效果损失地大幅度降 GPU，只剩两条路：
   - 启动期抓全 71 条 compute pipeline 的名字/调用栈，看 GPU-driven 可见性/分类链里是否有
    冗余 dispatch 或能合并的步骤（需要一次带启动 tracer 的构建和重启）；
   - 对 p19/p3/p8 做 shader 级别的改写/精度调整（工作量大、效果风险高，需要明确授权）。
4. 若允许时间/精度上的取舍，shadow depth pass、lightgrid 子集半速、shader 精度是候选，
   但都不符合“效果不减”，不会默认启用。
