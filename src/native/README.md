# src/native · 原生代码边界

这里只放**确定要用原生实现**的东西。`src/native/cmodule/*.c` 是 CModule 的**唯一来源**：
`tools/clean_base.py` 在读取 `src/js/*.js` 时，把 C 占位标记换成对应 `.c` 的正文（`load_c()`），
拼进 harness 后由运行时的 `new CModule(...)` 编译。JS 里不许再存一份 C 正文 ——
同一段 C 两份来源必然分叉（`oldmap` 四段就因此出现过「改了 src/js，产物没变」）。

例外：`cmodule/br_infil_dvar.c` 仍只是 C 层移植的落点与 ABI 记录（没有占位标记引用它）；
设备上真正运行的是 `src/js/br_infil.js`。

## 什么时候才允许把逻辑移到这里

必须同时满足：

1. 已经用帧时间/CPU 数据证明它是热点（见 docs/testing.md 第 3 节）；
2. 逻辑是纯函数式或只做固定偏移读写，不依赖引擎回调时序；
3. 有可控的失败行为：出错时最多是本功能失效，不能让进程崩。

只满足「看起来更快」不构成理由。

## 目录约定

```
src/native/
  cmodule/     内联进 harness 的 C 源码（clean_base.load_c 读取）+ ABI 记录
  lib/         需要作为独立 .so 打包的代码（当前为空，未启用）
```

### 引用方式（构建期）

`src/js/*.js` 里把 C 正文换成一个占位标记，引号保持该块原来的形态：

```js
const BRD_C = `/*__C_INCLUDE__:br_director.c__*/`;
var KBM_C="/*__C_INCLUDE__:kbm.c__*/";
var OMC=String.raw`/*__C_INCLUDE__:oldmap_install.c__*/`;
```

`clean_base.C_INCLUDES` 记着每个文件的容器引号与转义方式（`tpl` / `dq` / `raw`），
所以填回去的文本和「C 直接写在 JS 里」逐字节一致，harness 的字节数 / 哈希不变。
找不到文件、空文件、CRLF、未登记的标记一律 `die()`（构建期停，不许静默跳过）。

当前接入的 11 段：`alldl.c`、`br_director.c`、`gpu_batch.c`、`kbm.c`、`offline_start.c`、`oldmap_install.c`、`oldmap_hooks.c`、`perf_stats.c`、`pool_fast.c`、`res_bridge.c`、`snd_out.c`。其中 `gpu_batch.c` / `oldmap_hooks.c`
里带 `${...}`（JS 侧求值的插值，`raw` 原样插入）；`oldmap_install.c` 是 `String.raw` 模板的原文。
**这三处不许把反斜杠 / `${...}` 当普通文本改**，改了就换行为。

新增一段 C：放 `.c` → 在 `C_INCLUDES` 登记引号与模式 → JS 里写占位标记 → 跑 `python tools/check.py`。
**不要再回到模板线**（它不进发布包）。

音频 PCM（s16）同样只放 `src/audio/`，通过 `B64_INCLUDES` / `/*__B64_INCLUDE__:...__*/`
在构建期转成 base64 内嵌进 harness；设备端临时文件不再是运行依赖。

## 硬约束

- 不允许在这里起常驻线程后不管生命周期；CModule 被回收后代码页会消失。
- 所有跨模块调用必须显式传指针，禁止依赖全局可写变量（CModule 数据段只读）。
- 改动任何偏移前先更新 `abi/3.10-cn.json` 并跑 `python tools/check.py`（内含 ABI 校验）。
