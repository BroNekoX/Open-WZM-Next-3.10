# WZM Nexter 外部更新

## 在手机上使用

首页「更新 WZM」按数字编号比较；未带版本标记的旧 Next 包可以首次迁移。若要修复同版，点下方「强制更新 / 重新安装」并确认。两种操作都重新请求已签名清单，不使用上次下载的增量。强制更新允许同号，不允许降级，也不会跳过签名和完整性检查。

默认先访问 `gh-proxy.com` 的 GitHub Raw 镜像。自动模式遇到超时、HTTP 错误或无效网页时再试 GitHub Contents、Raw、jsDelivr；手选线路只试该线路。签名无效时停止。所有线路都返回 404 表示仓库尚无对应文件，不是 Shizuku 授权问题。设置 → 功能可切换线路、自动检查和仅 Wi-Fi 下载。

当前更新通道只支持 `com.activision.callofduty.wzm310x` 及预期签名。其他识别出的 WZM 可以选择为文件维护目标，不能混用更新包。第一次安装需要用户在 Android 中允许 Nexter 安装未知应用，返回后继续。最后在系统安装器确认；取消不会卸载游戏。更新不使用 Shizuku、root 或游戏内 Lua 在线通道。

## 版本和构建

唯一版本文件为 `src/version.txt`，格式 `71010(v7.1.0)`。数字版本与安卓包的 versionCode 相互独立。`vX.Y.Z-betaN` 自动计算 `X × 10000 + Y × 1000 + Z × 100 + N`，Y 和 Z 各一位，N 为 1–99。其他命名须在正式打包时同时给出 `--code`。新版本号必须递增。页面模板的唯一占位符在构建时渲染，关于页和加载页右下角读同一个标记。不要改生成物或手动替换模板里的数字。

在完整开发工作区根目录执行。公开仓库只提供项目源码和增量，不包含游戏基线、SDK、私有签名材料或完整 APK。

```powershell
python tools/check.py
python tools/pack.py --splits-only                  # 日常开发，不提升版本、不发布
python tools/pack.py --splits-only --stage-nexter   # 为当前编号制作本地增量、同步公开源码
```

以下仅为**下一次明确要求发布新版本**时的例子，不要在日常开发执行：

```powershell
python tools/pack.py v7.1.1 --release --code 71100  # 示例：正式版显式编号，输出完整包并暂存增量
# 审核 ref/openwzm/Open-WZM-Next-3.10 的 git status、源码差异和新增文件后：
python tools/pack.py --push-nexter                  # 检查并推送已暂存版本，不重新打包
```

`--release` 不自动推送。`--push-nexter` 只允许指定的公开仓库 `origin/main`，推送前重跑门禁、核对源码、清单签名、分包与增量哈希。网络失败可单独重试推送，禁止强推。相同编号的已发布内容不可替换。开发者使用的 ADB 调试文件与在线更新无关。

## 更新格式与回归

`updates/nexter/version.json` 关联 `<数字编号>/base.nx`、`arm.nx`。清单签名覆盖包名、版本、分包和增量的大小与 SHA-256。增量带有已签名 APK 的结构、受控条目与原签名；未变条目按名称从本机 APK 复制原始压缩字节。Lua、JS、内联 C 模块、启动页及自建 `libnexter_*.so` 都可随分包更新；不是在手机编译源码，不下发私钥。单个增量上限 64 MiB。不兼容的旧包会在重建校验时停止，不会先卸载。

Nexter 逐块写入 `PackageInstaller` 的继承会话，仅替换 `base.apk` 和 `config.arm64_v8a.apk`，其他分包沿用本机文件。校验最终 SHA-256，并再次检查本机安装信息后才提交。无需下载完整资源包。

发布前将实际旧包的 `base.apk`、`arm.apk` 放入 `work/tmp/nexter-verification/`，在 `ref/wzm-nexter` 执行 `./build.ps1 --offline testDebugUnitTest assembleDebug --rerun-tasks`。核对 `UpdatesTest` 无跳过并确认重建通过。发布后检查镜像清单及两份增量的 SHA-256，再在手机上检查版本。

## 外部文件

Shizuku 可用无线调试、USB ADB 或 root 模式启动，Nexter 不自行请求 su。授权后点击首页「刷新」。仅支持主用户，只操作所选 WZM 的 `Android/data/<包名>/files` 内指定目录和文件，不访问游戏内部数据。键位和设置备份按包名隔离，保存在 Nexter 私有目录。键位收集带布局标记的账号目录，恢复只覆盖仍存在的原路径。清理、备份、恢复前请完全退出游戏。

## Recomp 独立通道

`updates/nexter/foreign/version.json` 与 Next 使用相同的签名协议。Recomp 使用 `71010(v7.1.0-recomp.202701010023-otherwzm)` 形式标明内嵌构建号。Nexter 以已安装分包为准，不再读写 `wzm_nexter.json` 或 `wzm_bundle.json`。切换与恢复均由系统安装器确认，无需 Shizuku。详见 [切换](FOREIGN-MODE.md) 和 [同步](FOREIGN-SYNC.md)。
