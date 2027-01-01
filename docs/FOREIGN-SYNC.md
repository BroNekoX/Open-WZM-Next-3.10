# 同步 Recomp 独立通道

在完整工作区根目录运行。Next 代码、数字编号、正式分包和签名材料不随 Recomp 更新改变。

```powershell
python tools/sync_foreign.py --stage
python tools/check.py
# 仅 RESULT PASS 后执行
python tools/foreign_variant.py build
python tools/foreign_variant.py stage
python -c "import sys; sys.path.insert(0,'tools'); import nexter,paths; from pathlib import Path; print(nexter.verify_foreign_staged(Path(paths.OPENWZM),Path(paths.SPLITS)))"
cd ref/wzm-nexter
.\build.ps1 --offline testDebugUnitTest assembleLocal
```

- 首步按上游 Android `mod.json` 解析日期、文件名、大小和 SHA-256，保存原始镜像。离线可追加 `--index path/to/mod.json --bundle path/to/wzm_bundle_YYYYMMDDHHMM.json`。哈希校验不能替代上游来源审查，签名前应核对可信发布记录。
- 每次上游脚本或 Next 基线更新都重建两份增量。构建需要 Node.js 做语法检查。适配器只改打包副本；如果上游更新器或页面锚点改变，先核对 `adapt_bundle`，不要放宽校验。汉化也仅限明确的界面文本。
- 汉化映射在 `tools/foreign_zh.py`：`LAUNCHER` 按「英文片段 + 中文 + 应出现次数」逐条核对，`NOTES_NEWEST` 是 bundle `notes` 首段（最新一版 BUILD 日志）的整行映射。上游改文案、加条目或调整页面结构时，`adapt_bundle` 直接抛错并指出哪一条对不上，照着补表即可；历史日志、`js`、`defaultLua`、`gfx` 和 `source/` 镜像一律不动。
- 发布校验核对清单签名、内嵌代码、启动页、增量哈希及双向还原。旧版 `-otherwzm` 外置包不能作为更新目标。两个版本仍沿用同一个 Next 数字编号，Recomp 同编号更新比较 12 位构建号。
- [本地双向验收](FOREIGN-MODE.md) 完成后，检查公开仓库差异。仅在用户明确要求时提交和推送；不要发布私钥或完整游戏 APK。
