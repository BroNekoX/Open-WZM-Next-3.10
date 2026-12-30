# -*- coding: utf-8 -*-
"""全仓路径契约。所有工具只从这里取路径 —— 目录搬家只改本文件。

    src/        唯一可编辑源（lua / js 块 / 页面）
    abi/        机器契约（偏移 + 基线指针），校验器核对
    tools/      可执行工具（bin/ 放第三方二进制，不进版本库）
    dist/       成品包（release/ 对外、internal/ 内部迭代、keys/ 签名）
    unpacked/   解包产物（splits / harness / 基线原版 / 别人家的包）
    reverse/    逆向成果（findings / data / crashes / tools / inbox）
    ref/        只读原始素材（libgame.so、openwzm 分析表、第三方包）
    work/       临时产物、调研记录与备份，只有 tmp/ 可清理
    archive/    历史只读

约定：路径都是相对仓库根的 POSIX 风格字符串，工具自己在 main 里 os.chdir(ROOT)。
不要在 import 时改工作目录或创建目录（import 有副作用会让测试互相污染）。
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def p(*parts):
    return os.path.join(*parts)


# --- 源 -------------------------------------------------------------------
SRC = 'src'
LUA = p(SRC, 'lua')
JS_BLOCKS = p(SRC, 'js')                       # /* GENERATED:xxx */ 块的唯一源
BODY_LUA = p(LUA, 'lab_boot.lua')              # 旧引导体路径，仅用于检测遗留文件
PAGE_LUA = p(LUA, 'lab_page.lua')              # 页面主体（菜单骨架）
GAME_VERSION = p(SRC, 'version.txt')
PAGE_HTML = p(SRC, 'web', 'index.html')        # 启动页（进 base.apk）
WEB = p(SRC, 'web')                            # 启动页资源（offline.js 等）
NATIVE = p(SRC, 'native')
NATIVE_LIBS = p(NATIVE, 'lib', 'arm64-v8a')    # 可选自建 .so（libnexter_*.so；目录可缺省）

# --- 机器契约 -------------------------------------------------------------
ABI = p('abi', '3.10-cn.json')
BASELINE = p('abi', 'baseline.json')           # 打包基线指针（唯一认这个）

# --- 可再生产物 -----------------------------------------------------------
WORK = 'work'
TMP = p(WORK, 'tmp')
CHECK_DIR = p(TMP, 'clean_check')              # check 的 dry-run 输出与基线缓存
CHECK_HARNESS = p(CHECK_DIR, 'harness.js')
CHECK_MANIFEST = p(CHECK_DIR, 'manifest.json')
RECORDS = p(WORK, 'records')                  # 保留的调研压缩包与验收证据
OLDMAP_WATCH = p(WORK, 'oldmap_watch')

# --- 解包 -----------------------------------------------------------------
UNPACKED = 'unpacked'
SPLITS = p(UNPACKED, 'splits')                 # 当前基线的 5 个 split；arm.apk 是构建输出
HARNESS_SPLICED = p(UNPACKED, 'harness', 'current.js')   # 本次拼装出的 harness（出包用）
BASE_HARNESS_CACHE = p(UNPACKED, 'harness', 'baseline.js')  # 基线 harness 解包缓存（带 pin 校验）

# --- 成品 -----------------------------------------------------------------
DIST = 'dist'
DIST_RELEASE = p(DIST, 'release')              # 对外发布：dist/release/<ver>/*.apks
DIST_INTERNAL = p(DIST, 'internal')            # 内部迭代：dist/internal/<ver>.apks
KEYS = p(DIST, 'keys')
KEYSTORE = p(KEYS, 'wzm.keystore')             # repack_harness 签名用
MANIFEST_MD = p(DIST, 'MANIFEST.md')           # inventory.py 生成

# --- 逆向 -----------------------------------------------------------------
REVERSE = 'reverse'
FINDINGS = p(REVERSE, 'findings')              # 结论性文档（每条标证据等级）
REVERSE_DATA = p(REVERSE, 'data')              # 表、偏移导出、旧脚本
REVERSE_TOOLS = p(REVERSE, 'tools')            # 逆向辅助脚本
CRASH = p(REVERSE, 'crashes')
CRASH_REPORTS = p(CRASH, 'reports')            # crash.py 输出
CRASH_LOGS = p(CRASH, 'logs')                  # 玩家导出的 WZM-logs.txt
CRASH_INBOX = p(CRASH, 'inbox')                # 待分诊的原始材料

# --- 只读素材 -------------------------------------------------------------
REF = 'ref'
LIBS = p(REF, 'libs')
OPENWZM = p(REF, 'openwzm', 'Open-WZM-Next-3.10')
ANALYSIS = p(OPENWZM, 'work', 'analysis')
SYMBOLS = p(ANALYSIS, 'libgame_310.symbols')
FUNCTIONS_CSV = p(ANALYSIS, 'functions_310.csv')
XREFS_CSV = p(ANALYSIS, 'string_xrefs_310.csv')
THIRDPARTY = p(REF, 'thirdparty')

# --- 工具链 ---------------------------------------------------------------
BIN = p('tools', 'bin')
BUILD_TOOLS = p(BIN, 'android-14')             # apksigner / zipalign
ADB = p(BIN, 'platform-tools', 'adb.exe')
GHIDRA = p(BIN, 'ghidra')
CONFIGS = p('tools', 'configs')                # 设备侧 config.json 预设
