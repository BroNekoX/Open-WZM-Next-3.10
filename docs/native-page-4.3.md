# 用引擎自己的页面当底（原生页注册）

> 适用：3.10 / 前端 Lua（LUI + MenuBuilder）。目标是把自写的全屏页换成
> 「引擎注册页 + 自己的内容」，这样自带**原生返回按钮、原生标题、原生背景**，
> 不用手画，也不会在背景里露出大厅 3D 角色。

## 1. 关键结论

`MenuBuilder.BuildRegisteredType(name, controller)` 的 `controller` **必须是 table 或 userdata**。
传 `0` 会得到 `attempt to index a number value`（引擎页面内部会索引 controller 的字段），
传空表 `{}` 就能构建成功——引擎页面自己会因为缺字段退化成默认值。

```lua
local ok, menu = pcall(MenuBuilder.BuildRegisteredType, 'mobilegmsmenu', {})
```

`mobilegmsmenu` 是「模式选择」页，结构（实测 walk 出来的）：

```
Background
FrontendBackground > LUIImage      ← 原生背景（模糊的大厅，不是 3D 角色）
Darkener > LUIImage                ← 压暗层
TabsPlaceholder
ConfirmButton
GameModeCardGrid > MobileGMSCardContainer0..11
JoinWithCodeButton
MobileAltHeader
  ├ MobileBackButton               ← 原生返回按钮
  ├ Icon                           ← 右上角 ⓘ
  ├ MenuTitle                      ← 原生标题文字
  └ ActionButton
MobileGenericHeader
  ├ HeaderButtons / ChatNotification / CurrentGameModeTypeLogo
GradientRight
MobileGMSGameModeDescription
MobileGMSSquadSizeGroup
GridFadeMask
```

## 2. 做成「空页面 + 自己的内容」

```lua
local ok, menu = pcall(MenuBuilder.BuildRegisteredType, 'mobilegmsmenu', {})
if not ok or not menu then menu = MenuBuilder.BuildRegisteredType('uielement', 0) end

-- 遍历：LUI 元素用 getFirstChild / getNextSibling，不是 getChild(i)
local function findById(root, id)
  local function rec(e, d)
    if d > 5 then return nil end
    local c = nil
    pcall(function() c = e:getFirstChild() end)
    local n = 0
    while c and n < 64 do
      n = n + 1
      local cid = nil
      pcall(function() cid = c.id end)
      if cid == id then return c end
      local r = rec(c, d + 1)
      if r then return r end
      local nx = nil
      pcall(function() nx = c:getNextSibling() end)
      c = nx
    end
    return nil
  end
  return rec(root, 1)
end

-- 只留背景和头部
for _, id in ipairs({ 'GameModeCardGrid', 'JoinWithCodeButton', 'MobileGMSSquadSizeGroup',
                      'MobileGMSGameModeDescription', 'ConfirmButton', 'TabsPlaceholder',
                      'GradientRight', 'GridFadeMask', 'MobileGenericHeader' }) do
  local e = findById(menu, id)
  if e then pcall(function() e:RemoveFromParent() end) end
end

local title = findById(menu, 'MenuTitle')
if title then pcall(function() title:setText('本地对局') end) end

local info = findById(menu, 'Icon')
if info then pcall(function() info:SetAlpha(0) end) end
```

之后把自己所有控件 `menu:addElement(...)` 挂上去即可。注意原生头部约占顶部 88px，
内容整体下移避让。

## 3. 两个已踩过的坑

1. **不要改 `menu.id`**。原生返回按钮靠自己的 id 在菜单栈里找自己，
   改了 id 之后按钮点了只高亮、不关页。
2. **自定义注册页里，原生返回不会自己关菜单**（同一个 id 问题）。可靠的收尾是
   在返回按钮上补注册事件，复用「完成」那条已验证的关闭路径：

```lua
local back = findById(menu, 'MobileBackButton')
if back then
  pcall(function()
    back:registerEventHandler('button_action', function() closePage(); return true end)
    back:registerEventHandler('button_action_disable', function() closePage(); return true end)
  end)
end
```

`closePage` 用 `RequestAddMenu('MainMenuMobile', false, false, 0)`（异步、不在事件栈里拆菜单）。

## 4. 注册并推入

```lua
MenuBuilder.registerType('labmodeselect', function() return menu end)
FenceGroups.labmodeselect = nil          -- 空表会卡在 fenced=true
LUI.FlowManager.RequestAddMenu('labmodeselect', false, false, 0)
```

## 5. 顺带：所有已注册类型都能 lazy 加载

`MenuBuilder.registerType` 是 Lua 函数，可以直接包一层记录名字，
用户点到哪个页面就能看到它的类型名（`build:` 前缀那条日志），
再用 `BuildRegisteredType(name, {})` 复现。这是我们找到原生页的入口。
