# WZM 内置 UI 组件调研（2026-12-18）

> 只读子代理调研；不是官方 API 文档。结论的证据等级按 AGENTS §5：本工程源码/反编译是 static，
> 参考包扫描器识别出的控件类型只能算 hypothesis（未在本包真机确认）。

## 结论

1. **没有找到可 `new` 的、带 WZM 外观的 Tab / 开关 / 卡片 / 列表控件。** 本工程和可查到的参考脚本里
   `UITab / UICheckbox / UISwitch / UIToggle / UIList / UICard` 都没有构造器。
2. **现在的按钮已经是引擎内置的 `LUI.UIButton`**，只是底色、字和描边全部自己画。控件层面没有
   更高一级的“WZM 风格按钮”可换；能换的是配色、字号、间距和排布。
3. **原生菜单里的 Tab / 开关确实存在，但只能从已存在的菜单树上找。** `MainMenuMobile` 的
   `tab0..tab3 / SettingsButton / MobilePlayButton / MobileGameModeSelected`，`mobilegmsmenu` 的
   `GameModeCardGrid / ConfirmButton / MobileGenericHeader` 等都是具体页面对象，没有按名字
   创建一个原生 Tab / 开关的接口。不能用它们给自建页做控件。
4. **参考 otherwzm 的通用手柄导航**会读 `_typeName`（含 Tab/Switch/Toggle/Selector）、`_isGrid`、
   `m_eventHandlers` 等内部字段来识别控件；这是“识别已有对象”，不是构造 API。本包有没有这些
   对象必须做一次真机 UI 树 dump 才知道。
5. 最稳妥的路线：**保留现在的 `LUI.*` 原语和自建页骨架，只做 WZM 风格换皮**；想换“真·原生”
   控件，先做只读 UI 树 dump，不要直接把 hypothesis 写进正式逻辑。

## 1. 可可靠构造和调用的 LUI 原语

| 构造器 | 本工程实际用过的方法 |
|---|---|

| `LUI.UIElement.new()` | `SetAnchorsAndPosition`、`addElement`、`getFirstChild/getNextSibling`、`RemoveFromParent`、`SetAlpha`、`SetVisible`、`getRect`、鼠标/触摸树标志 |
| `LUI.UIText.new()` | `SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))`、`SetFontSize`、`SetAlignment`、`SetRGBFromInt`、`setText` |
| `LUI.UIImage.new()` | `SetRGBFromInt`、`SetAlpha`、`setImage(RegisterMaterial(MP.GetLobbyMapImage(ref)))` |
| `LUI.UIButton.new()` | `registerEventHandler('button_action', fn)`、`processEvent({name='button_action'})`、`SetButtonDisabled(false)` / `button_action_disable`（见 `boot_page.lua`） |

相关入口：`lab_page.lua` 的 `button()` / `mkLabel()` / `mkTile()` / `mapCard()`，以及 `part_settings.lua`、
`part_match.lua`、`part_br.lua`、`part_lanroom.lua`、`part_pchub.lua` 都是这套原语手摆。
`LUI.UIBorder/UIBlur/UITimer` 只在旧参考文本里出现过，本工程没用过。

## 2. 原生菜单对象（只能按 id 找，不能 new）

- `mobilegmsmenu`（`lab_page.lua` 的 `nativeBase()` 用）：`TabsPlaceholder`、`GameModeCardGrid`、
  `JoinWithCodeButton`、`MobileGMSSquadSizeGroup`、`ConfirmButton`、`MobileBackButton`、`MenuTitle` 等。
  当前代码把原生内容删掉，只留背景/头/返回。
- `MainMenuMobile`：`MobileMainHubLayout.MobilePlayPanel.MobilePlayButton / MobileGameModeSelected`、
  `HeaderRight.SettingsButton`、`MobileMainHubBottomLeftMenuStack → tabNavigator → tab0..tab3`。
  本工程实调过其中几个（按对象 `processEvent('button_action')`）。它们是主菜单状态机的一部分，
  不是给自建页注入内容的组件库。
- `MenuBuilder.BuildRegisteredType('mobilegmsmenu', {controller})` 的 `controller` 必须是 table/userdata；
  传数字 0 会 `attempt to index a number value`。`FenceGroups[name]=nil` 后才能 `RequestAddMenu(name, ...)`。

## 3. 参考包的识别线索（hypothesis）

`otherwzm` 的通用导航会读：`e._typeName` 含 `Tab` → 当 tab；含 `Switch/Dropdown/Toggle/Check/Selector` →
视为行内开关；`e._isGrid` → 可调 `GetNumRows/GetNumColumns/GetElementAtPosition(c,r)/SetTargetColumn/Row`；
`e.m_eventHandlers` 里有 `button_action / button_left / touchend`；`e._focusable` 判焦点。这些都是对
原生菜单已有对象的反射，不是官方构造函数；本包尚未做 UI 树 dump，因此“本包也有这些类型”只能记
hypothesis。

## 4. 对当前自绘 UI 的影响

自建 UI 和 WZM“风格不符”不是因为没有用原生控件，而是配色/字号/间距不同：本工程有 `C_*` 七个颜色
（`C_PANEL` 0x161c23、`C_ON` 0xc7a03a 等）、`TS=1.3`、`YOFF=72`、`UIK` 再缩放，页签是左侧竖排。
参考 WZM-like 取值是 accent 0xE4E454、dark 0x0B0A0A、panel 0x18191A、灰 0x999999（静态参考，不是官方
design token）。如果只求更像，先改这些数值层、统一按钮高度和分隔线，比换原生对象风险小得多。

## 5. 建议的验证顺序

1. 离线：`python tools/check.py`；`tests/lua/test_contract.py`、`tests/python/test_match_options_ui.py` 等
   已用 Lupa + LUI 桩真跑按钮回调，但这只证编译/接线，不证引擎对象存在或触摸生效。
2. 必须真机（最低成本只读）：在 UI 稳定（`top.onTop and not top.opening`）时，对当前菜单做一次限深、
   限节点、全部 pcall 的树 dump，记录 `id / _typeName / _isGrid / _focusable / GetAlpha() / getRect() /
   m_eventHandlers keys`；再用 `debug.getupvalue(MenuBuilder.BuildRegisteredType, 1)` 列出已注册菜单类型。
   输出走 `Lab.log` / `state.json`，不要热路径写 `/sdcard`。
3. 只有 dump 证明确实存在原生 Tab/Switch 对象，才做单页小改并立刻真机看菜单栈；否则继续 `LUI.UIButton`。

## 6. 风险

- UI VM 重建后旧控件引用会失效；只操作当前 `top.menu` 的对象，不缓存跨 VM 引用。
- `button_action` 回调必须 pcall；不要在回调调用栈里同步切菜单（用 `LUI.timer` 下一拍）。
- 隐藏原生控件要 pin `SetAlpha` 并关输入，`SetVisible(false)` 不够。
- 不要在每拍遍历原生菜单树；参考包在菜单 teardown 时扫树出现过原生 fault。
- `lab_page.lua` 末尾“后来加的 UIElement 收不到 button_action”是旧的坐标误判，CHANGELOG 已注明它不成立。
