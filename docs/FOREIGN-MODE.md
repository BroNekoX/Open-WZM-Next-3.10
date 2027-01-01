# WZM Next 老外版本（「变为老外版本」）

Nexter 首页「切换到 Recomp（老外版）」把已选的 `com.activision.callofduty.wzm310x` 切换到
Warzone-Mobile-Recompiled Android 变体，仍保持 Next 的包名、签名、游戏数据和系统
`PackageInstaller` 更新流程。点「强制更新 / 重新安装」即可装回 Next。

## 关键设计

- 老外 bundle 在发布阶段经过 `source.json` 的大小、SHA-256、JSON 结构校验。
- `tools/foreign_variant.py build` 把完整 bundle 直接嵌入变体 `arm.apk` 的 harness。
- 老外启动页仍由变体 harness 应答，但脚本和 launcher 都来自 APK 内嵌 bundle。
- 启动页界面文字中文：`tools/foreign_zh.py` 的映射在 `adapt_bundle` 里按次数核对后替换，只覆盖 launcher 的按钮/卡片/状态提示和 `notes` 最新一版，`js` 与官方镜像不改。
- Nexter 切换时只使用签名清单绑定的 `base.nx` / `arm.nx`，从当前已安装分包重建并交给系统安装器。
- 切换老外版本不读写 `/sdcard/Android/data/<包名>/files`，不需要 Shizuku；Shizuku 只用于清理缓存、备份和恢复游戏文件。
- Nexter 通过 `assets/bootstrap/index.html` 中的 `wzm-next` 标记判断当前是 Next 还是 `-otherwzm` 变体，不使用外部状态文件作为模式依据。收到系统安装成功回调后，只有版本标记和两个已安装分包的 SHA-256 均匹配签名清单，才显示「分包校验通过」。

## 变体中替换的受控条目

| split | 条目 | 内容 |
|---|---|---|
| `arm.apk` | `lib/arm64-v8a/liblab.startup.so` | 保留基线 harness 其它代码，只替换 `const LAB_PAGE_LUA` 到 `log('lua-probe-installed');` 区间；新 bridge 内嵌完整 foreign bundle 并执行其 `js`。 |
| `base.apk` | `assets/bootstrap/index.html` | foreign launcher loader 和 `wzm-next` 的 `-otherwzm` 版本标记。 |

其余条目、签名证书、包名、`versionCode` 不变，因此它是同一应用的一次更新，不需要卸载。
Next 正式源码和正式分包构建逻辑不变。

## 发布流程

```powershell
# 同步并校验官方 bundle 到公开仓库镜像
python tools/sync_foreign.py --stage
python tools/check.py  # RESULT PASS 后继续

# 每次 bundle 更新，或 Next 明确发布新版本后，重建同签名 foreign 增量
python tools/foreign_variant.py build
python tools/foreign_variant.py stage
```

`build` 的输入是当前 `unpacked/splits` 和 `unpacked/harness/baseline.js`，并会自检
增量可从当前 Next 分包逐字节重建出变体。`stage` 只写公开仓库的额外
`updates/nexter/foreign/` 通道；推送 GitHub 仍需明确执行发布流程。

## 运行和回退

- 变体运行不依赖 `wzm_bundle.json`；旧版本遗留的外部 bundle/标记文件不会决定当前模式。
- `installed()` 读取 `wzm-next` 标记：Next 显示 `v7.1.0`，老外变体显示
  `v7.1.0-recomp.202701010023-otherwzm`。
- 同版本切换使用 `reinstall = true`，防止数字版本号相同被更新门禁拒绝。
- 系统安装器取消或失败时，原游戏安装保持不变；Nexter 不卸载游戏，也不修改 `data/data`。

## 本地验证与故障定位

自 Nexter v1.1 起，`local` 和 `release` 均内置当前编号的两份清单、四份 `.nx`；缺少任一项或编号不匹配则构建失败。同编号跨版本切换优先使用内置增量，不依赖 GitHub、Shizuku 或 Wi-Fi。普通检查、同通道重装和不带内置包的构建访问仓库。正式远程切换要先发布 `foreign` 通道；404 不等于切换成功。

1. 退出 WZM，关闭 Shizuku。安装 local 版 Nexter，在首页点「切换到 Recomp」。取消系统确认，应仍显示原版。
2. 再次切换并确认安装。核对首页 Recomp 构建号、启动页和大厅；无响应时会显示重试，不会自动跳过。
3. 退出游戏后点「强制更新 / 重新安装」→「恢复」，确认重新显示 Next 版本并核对原键位。游戏桌面名称不用于判定模式。

适配器只对暂存的上游脚本副本禁用外部 bundle 更新，原始镜像不改；脚本更新由 Nexter 的签名通道承担。见 [同步说明](FOREIGN-SYNC.md)。
