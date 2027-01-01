# 老外 bundle 同步约束

这个目录是 Nexter 的**老外版本独立通道**，不是 Next 正式构建输入。

## 更新官方 bundle

在完整工作区根目录执行：

```powershell
python tools/sync_foreign.py --stage
```

网络不可用时可以把从官方 release 下载的两个文件放到临时目录，再执行：

```powershell
python tools/sync_foreign.py --stage --index path\mod.json --bundle path\wzm_bundle_YYYYMMDDHHMM.json
```

脚本会校验 `api`、日期版 `bundle` 文件名、大小、SHA-256、版本号和必需字段，随后原子写入：

- `source.json`：官方版本索引的仓库镜像，额外带 `path`；
- `source/wzm_bundle_*.json`：已校验的 bundle。

脚本不会提交、推送，也不会修改 `src/` 或 Next 正式分包。

## Next 升版本后

老外 APK 增量是从当前 Next 分包生成的。每次 bundle 更新或 Next 明确发布新版本后，都执行：

```powershell
python tools/check.py  # 仅 RESULT PASS 后继续
python tools/foreign_variant.py build
python tools/foreign_variant.py stage
```

按 `docs/FOREIGN-SYNC.md` 运行 `verify_foreign_staged` 并构建 local 版 Nexter。关闭 Shizuku 后验证双向切换、系统取消和启动页。只有用户明确要求才提交或推送。

## 汉化边界

不要直接对 `js`、`defaultLua`、`gfx` 做全局替换，这些字段是代码，替换会破坏语法或逻辑。
汉化只允许在 `adapt_bundle` 中对确认过的 launcher 文本做精确映射，不修改官方镜像或 `source.json`。
脚本随已签名的 arm 增量安装，不依赖外部 bundle 或 Shizuku。
