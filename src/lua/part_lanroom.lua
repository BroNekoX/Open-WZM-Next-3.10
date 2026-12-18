-- ============================================================================
-- part_lanroom.lua —— 局域网房间页（自绘，代替进入别人房间后的原生大厅）
--
-- 为什么单独一页：join 成功后引擎的 MainMenuMobile 会被 party UI 重建/闪屏；
-- 再把玩家放回原生大厅等于把不稳定的世界重新交给他。这里只读 party DataSource，
-- 画固定玩家行、主机设置提示和「配装 / 退出房间 / 开始游戏」。不改任何引擎
-- selection，不 LoadFile 重建 MainMenu（那正是「加入后一直闪大厅」的路径）。
--
-- 拼在 lab_page.lua 的同一个 chunk（return M 之前），直接复用 px/mkLabel/mkTile/
-- fullscreen/setVisible/C_*；重新打开/从局内回来时整个 builder 会重建新对象，
-- 旧 VM 的控件引用绝不跨 VM 使用（pcall 兜不住已释放控件上的原生调用）。
-- ============================================================================

-- 只读 roster；与 lab_page.lua 原 lanPlayers 的过滤规则一致（xuid<2^32 是人机）。
-- 返回名字/房主标志/自己/方阵（team: 1 战术核心、2 特别小组、0 未分配）。
local function partLanRoomRoster(lab)
  local list = {}
  local n = 0
  if type(Lobby) == 'table' and type(Lobby.GetCurrentNumLobbyMembers) == 'function' then
    pcall(function() n = tonumber(Lobby.GetCurrentNumLobbyMembers(0)) or 0 end)
  end
  local ds = type(LUI) == 'table' and LUI.DataSourceInGlobalModel or nil
  if type(ds) == 'table' and type(ds.new) == 'function' then
    for i = 0, math.min(n, 18) - 1 do
      local name, idx, xuid, mine, team
      pcall(function() name = ds.new('alwaysLoaded.activeParty.members.' .. i .. '.gamertag'):GetValue(0) end)
      pcall(function() idx = tonumber(ds.new('alwaysLoaded.activeParty.members.' .. i .. '.memberIndex'):GetValue(0)) end)
      pcall(function() xuid = tonumber(ds.new('alwaysLoaded.activeParty.members.' .. i .. '.xuid'):GetValue(0)) end)
      pcall(function() mine = ds.new('alwaysLoaded.activeParty.members.' .. i .. '.isMyPlayer'):GetValue(0) end)
      pcall(function() team = tonumber(ds.new('alwaysLoaded.activeParty.members.' .. i .. '.team'):GetValue(0)) end)
      name = tostring(name or ''):gsub('%(.*$', '')
      if xuid and xuid < 4294967296 then name = '' end
      if name ~= '' and not name:find('xhash', 1, true) and name:sub(1, 1) ~= '@' then
        local meName = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
        list[#list + 1] = { name = name, host = (idx == 0), me = (mine == true) or (meName ~= '' and name == meName),
                            idx = idx, xuid = xuid, team = team }
      end
    end
  end
  if #list == 0 then
    local nm = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
    if nm == '' and type(Lobby) == 'table' and type(Lobby.GetLobbyHostGamertag) == 'function' then
      pcall(function() nm = tostring(Lobby.GetLobbyHostGamertag(0) or '') end)
    end
    if nm:find('xhash', 1, true) or nm:sub(1, 1) == '@' then nm = '' end
    if nm == '' then nm = '你' end
    local st = rawget(_G, 'ProjectWZMLanState')
    local host = rawget(_G, 'ProjectWZMLanHosting') == true or
                 (type(st) == 'table' and (st.hosting == true or st.hosting == 1))
    list[1] = { name = nm, host = host, me = true, idx = 0, team = tonumber(lab and lab.side) }
  end
  table.sort(list, function(a, b)
    if a.host ~= b.host then return a.host == true end
    return (tonumber(a.idx) or 999) < (tonumber(b.idx) or 999)
  end)
  return list
end
M.lanRoomRoster = partLanRoomRoster

function M.buildRoom(parent)
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  if type(lab) ~= 'table' or not parent then return nil end
  pageScale()
  -- 原生 MainMenuMobile 之上盖一整屏自绘层（不 RequestAddMenu、不改 menu stack）。
  -- 进原生 Gear Up 时引擎会把 Gear Up 菜单压在 MainMenu 之上；返回后这层还在。
  local menu = fullscreen()
  local bg = LUI.UIImage.new()
  bg:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  bg:SetRGBFromInt(0x0c1015)
  bg:SetAlpha(0.97)
  menu:addElement(bg)
  parent:addElement(menu)

  local role = 'solo'
  local leaving = false
  local startBtn, leaveBtn, gearBtn, waitLbl

  -- 整屏底。nativeBase 保留的 mobilegmsmenu 部件盖不住这里；我们自己的标题画在底上。
  mkTile(menu, -1090, -470, 2180, 900, C_PANEL, 0.94)

  local roleLabel = mkLabel(menu, '局域网房间', -1040, -443, 2000, 48, 30, C_TXT, LUI.Alignment.Left)
  local subLabel  = mkLabel(menu, '', -1040, -397, 2020, 30, 18, C_HINT, LUI.Alignment.Left)

  -- 左：房间信息 / 状态；右：固定 12 行玩家。
  mkTile(menu, -1040, -350, 900, 610, C_PANEL, 0.55)
  mkTile(menu, -100, -350, 1060, 610, C_PANEL, 0.55)
  mkLabel(menu, '房间信息', -1015, -326, 420, 46, 26, C_TXT, LUI.Alignment.Left)
  mkLabel(menu, '玩家', -75, -326, 260, 46, 26, C_TXT, LUI.Alignment.Left)
  local countLabel = mkLabel(menu, '', 650, -322, 360, 42, 20, C_DIM, LUI.Alignment.Right)

  local roleLine   = mkLabel(menu, '', -1015, -272, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local hostLine   = mkLabel(menu, '', -1015, -230, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local mapLine    = mkLabel(menu, '', -1015, -188, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local modeLine   = mkLabel(menu, '', -1015, -146, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local botsLine   = mkLabel(menu, '', -1015, -104, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local peopleLine = mkLabel(menu, '', -1015, -62, 860, 36, 21, C_TXT, LUI.Alignment.Left)
  local addrLine   = mkLabel(menu, '', -1015, -20, 860, 36, 19, C_DIM, LUI.Alignment.Left)
  local stateLine  = mkLabel(menu, '', -1015, 42, 860, 36, 19, C_ON, LUI.Alignment.Left)
  local hintLine   = mkLabel(menu, '', -1015, 88, 860, 64, 18, C_HINT, LUI.Alignment.Left)
  local keepLine   = mkLabel(menu, '对局结束后房间会保留，大家会回到这里等房主开下一局。', -1015, 162, 860, 60, 18, C_HINT, LUI.Alignment.Left)

  local rowBoxes, rowName, rowTeam, rowTag = {}, {}, {}, {}
  for i = 1, 12 do
    local y = -278 + (i - 1) * 41
    local box = fullscreen() menu:addElement(box)
    mkTile(box, -75, y, 1010, 38, C_PANEL, 0.5)
    rowName[i] = mkLabel(box, '', -55, y + 1, 470, 36, 20, C_TXT, LUI.Alignment.Left)
    rowTeam[i] = mkLabel(box, '', 450, y + 1, 230, 36, 17, C_DIM, LUI.Alignment.Left)
    rowTag[i]  = mkLabel(box, '', 730, y + 1, 250, 36, 17, C_DIM, LUI.Alignment.Right)
    setVisible(box, false)
    rowBoxes[i] = box
  end

  local function roomButton(id, label, x, y, w, h, fn, size, accent)
    local e = LUI.UIButton.new()
    e.id = id
    e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y + YOFF), px(y + h + YOFF))
    local fill = LUI.UIImage.new()
    fill:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
    fill:SetRGBFromInt(accent and C_ON or C_OFF)
    e:addElement(fill)
    local fs = (size or 22) * TS
    local t = LUI.UIText.new()
    t:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(-w / 2), px(w / 2), px(-fs * 0.85), px(fs * 0.85))
    t:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))
    t:SetFontSize(px(fs))
    t:SetAlignment(LUI.Alignment.Center)
    t:SetRGBFromInt(accent and C_TXT_ON or C_TXT)
    t:setText(label)
    e:addElement(t)
    e:registerEventHandler('button_action', function()
      local ok, err = pcall(fn)
      if not ok then rawset(_G, 'ProjectWZMPageError', 'lanroom:' .. tostring(err)) end
      return true
    end)
    menu:addElement(e)
    return e, t
  end

  -- 找原生 main menu 上的 tab3（已验证：press 后 top.name == MobileCustomizationHub）。
  -- 只在按下按钮时重新查整棵树，缓存会在 MainMenu 重建后变旧。
  local function findDeep(root, id, depth)
    if not root or depth > 10 then return nil end
    local eid = nil
    pcall(function() eid = root.id end)
    if eid == id then return root end
    local c = nil
    pcall(function() c = root:getFirstChild() end)
    local k = 0
    while c and k < 240 do
      k = k + 1
      local r = findDeep(c, id, depth + 1)
      if r then return r end
      local nx = nil
      pcall(function() nx = c:getNextSibling() end)
      c = nx
    end
    return nil
  end

  local function openGear()
    local fm = LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
    local mainMenu = nil
    for _, mi in ipairs(fm.menuInfoStack or {}) do
      if mi.name == 'MainMenuMobile' and mi.menu then mainMenu = mi.menu break end
    end
    if not mainMenu then
      -- labmodeselect 打开后 MainMenu 不在 menuInfoStack 了（栈里只有本页），但选择卡控件还活着；
      -- 沿它往上走回原 MainMenu 树，tabNavigator/tab3 仍可 processEvent。
      local anchor = lab.mapChoiceButton or rawget(_G, 'ProjectWZMModeCard')
      if anchor then
        local root = anchor
        for _ = 1, 12 do
          local ok, p = pcall(function() return root:getParent() end)
          if not ok or not p then break end
          root = p
        end
        mainMenu = root
      end
    end
    local nav = mainMenu and findDeep(mainMenu, 'tabNavigator', 0)
    local gear = nav and findDeep(nav, 'tab3', 0)
    if not gear then
      rawset(_G, 'ProjectWZMPageError', 'lanroom:gear-widget-missing')
      pcall(function() hintLine:setText('未找到原生配装入口（请返回大厅后重试）') end)
      return
    end
    local ok = pcall(function() gear:processEvent({ name = 'button_action', controller = 0, target = gear }) end)
    if not ok then rawset(_G, 'ProjectWZMPageError', 'lanroom:gear-press-failed') end
  end

  local function refresh()
    local st = rawget(_G, 'ProjectWZMLanState')
    if type(st) ~= 'table' then st = {} end
    local list = partLanRoomRoster(lab)
    local n = #list
    local roleName = nil
    local rf = rawget(_G, 'ProjectWZMLanRole')
    if type(rf) == 'function' then
      local ok, r = pcall(rf)
      if ok then roleName = r end
    end
    local host = roleName == 'host'
    if roleName ~= 'host' and roleName ~= 'guest' and roleName ~= 'solo' then
      -- 旧 VM/旧构建缺 helper 时回退旧判定；我们的构建里 gate 与页面必须同一结论。
      host = rawget(_G, 'ProjectWZMLanHosting') == true
      if not host and (st.hosting == true or st.hosting == 1) then host = true end
      if not host then
        local ok, h = pcall(function()
          return Lobby.AreWePrivatePartyHost and Lobby.AreWePrivatePartyHost() or false
        end)
        if ok and h == true then host = true end
      end
      roleName = host and 'host' or ((n > 1) and 'guest' or 'solo')
    end
    local joinAt = tonumber(lab.lanRoomJoinAt) or 0
    local joining = (not host) and (n <= 1) and joinAt > 0 and (os.time() - joinAt) < 30
    role = joining and 'joining' or roleName

    local hostName = nil
    for i = 1, #list do if list[i].host then hostName = list[i].name break end end
    if not hostName and host then
      for i = 1, #list do if list[i].me then hostName = list[i].name break end end
    end
    if not hostName then hostName = '未知房主' end

    local stateTxt, hintTxt, roleTxt
    if role == 'host' then
      roleTxt = '局域网房间 · 你是房主 · 等待玩家加入'
      stateTxt = '房间已开启：本机在『局域网』中应答搜索'
      hintTxt = '其他玩家在「加入房间」搜索或输入本机 IP。人齐后点「开始游戏」。'
    elseif role == 'guest' then
      roleTxt = '局域网房间 · 已加入 ' .. hostName .. ' 的房间'
      stateTxt = '已加入，等待房主开始游戏'
      hintTxt = '等待期间可点「配装」调整装备；请勿按原生大厅的开始键。'
    elseif role == 'joining' then
      roleTxt = '局域网房间 · 正在加入…'
      stateTxt = tostring(st.status or '正在加入对局 …')
      hintTxt = '已发出加入请求，正在查找房主；失败时可点「退出房间」返回。'
    else
      roleTxt = '局域网房间'
      stateTxt = '当前不在有效房间内'
      hintTxt = '请在「加入房间」搜索，或回到大厅点「选择模式」重新开始。'
    end

    local mapRef = tostring(lab.selectedMap or '')
    local mapTxt, modeTxt, botsTxt
    if role == 'host' then
      local mn = mapRef
      for _, m in ipairs(rawget(_G, 'ProjectWZMMPMaps') or {}) do if m.ref == mapRef then mn = m.name end end
      for _, m in ipairs(BR_MAPS or {}) do if m.ref == mapRef then mn = m.name end end
      local md = tostring(lab.mpMode or 'war')
      for _, m in ipairs(rawget(_G, 'ProjectWZMMPModes') or {}) do if m.ref == md then md = m.name end end
      mapTxt = '地图：' .. tostring(mn)
      modeTxt = '玩法：' .. tostring(md)
      local ff = tonumber(lab.friendlyBots) or 0
      local ee = tonumber(lab.enemyBots) or 0
      local bd = tonumber(lab.botDifficulty) or 0
      botsTxt = '人机：我方 ' .. ff .. ' · 敌方 ' .. ee .. ' · 难度 ' .. (BOT_NAMES[bd + 1] or BOT_NAMES[1])
    else
      mapTxt = '地图：由房主决定（主机设置尚未同步）'
      modeTxt = '玩法：由房主决定'
      botsTxt = '人机：由房主决定'
    end

    local side = (tonumber(lab.side) == 1) and '战术核心' or '特别小组'
    local hostWho = hostName
    local addr = tostring(st.ip or '--') .. ':' .. tostring(st.port or 26016)
      .. '  ·  ' .. tostring(st.kind or '--')
    local sig = table.concat({ role, tostring(n), hostName, mapTxt, modeTxt, botsTxt, side,
      hostWho, addr, stateTxt, hintTxt }, '|')
    if sig == menu.__labRoomSig then return end
    menu.__labRoomSig = sig

    roleLabel:setText(roleTxt)
    roleLabel:SetRGBFromInt(role == 'guest' and C_ON or C_TXT)
    subLabel:setText(role == 'host' and '主持局域网房间 · 准备好后开始对局' or
      (role == 'guest' and '等待房主开局 · 你可以随时打开配装' or
       (role == 'joining' and '正在查找房主并加入房间…' or '未加入房间')))
    roleLine:setText('身份：' .. (role == 'host' and '房主' or (role == 'guest' and '加入玩家' or '未加入')))
    hostLine:setText('房主：' .. hostWho)
    mapLine:setText(mapTxt)
    modeLine:setText(modeTxt)
    botsLine:setText(botsTxt)
    if role == 'host' then
      peopleLine:setText('你的阵营：' .. side .. '  ·  玩家 ' .. n .. ' / 12')
    else
      peopleLine:setText('玩家：' .. n .. ' / 12')
    end
    addrLine:setText('本机：' .. addr)
    stateLine:setText(stateTxt)
    hintLine:setText(hintTxt)
    countLabel:setText(n .. ' 名玩家')
    setVisible(startBtn, role == 'host')
    setVisible(waitLbl, role ~= 'host')
    waitLbl:setText(role == 'guest' and '等待房主开始游戏…' or
      (role == 'joining' and '正在加入房间…' or '未在房间中'))
    setVisible(leaveBtn, true)
    if leaving then setVisible(startBtn, false) end

    for i = 1, 12 do
      local pl = list[i]
      if pl then
        local tag = (pl.host and '房主' or '') .. ((pl.host and pl.me) and ' · ' or '') ..
                    (pl.me and '你' or '')
        local tt = (pl.team == 1) and '战术核心' or ((pl.team == 2) and '特别小组' or '未分队')
        rowName[i]:setText(pl.name)
        rowTeam[i]:setText(tt)
        rowTeam[i]:SetRGBFromInt(pl.team == 1 and 0xc98b45 or (pl.team == 2 and 0x73aee0 or C_DIM))
        rowTag[i]:setText(tag)
        rowTag[i]:SetRGBFromInt(pl.host and C_ON or C_DIM)
        setVisible(rowBoxes[i], true)
      else
        setVisible(rowBoxes[i], false)
      end
    end
  end

  local function leaveRoom()
    if leaving then return end
    leaving = true
    lab.lanRoomDismissed = true
    lab.lanRoomJoinAt = nil
    if role == 'host' then
      local f = rawget(_G, 'ProjectWZMLanStop')
      if type(f) == 'function' then pcall(f) end
    elseif role == 'guest' then
      -- guest：走已有 lanadmin 通道，不直接改 UI（native 字段由 JS 按 g_party 校验）。
      lab.lanCmdSeq = (tonumber(lab.lanCmdSeq) or 0) + 1
      lab.lanAdminCmd = tostring(lab.lanCmdSeq) .. '|lobby_leave|'
      lab.lanRoomLeavingAt = os.time()
      -- otherwzm gfx:2384-2391 / 2485-2490: guest 离开后 1s 引擎会把私人大厅重新起回来；
      -- 不补这一步主菜单就一直挂旧成员表（和 stop host 打 xstopprivatematchlobby 后同一条）。
      rawset(_G, 'ProjectWZMLanRestartPartyAt', os.time() + 1)
    end
    setVisible(startBtn, false)
    pcall(function() waitLbl:setText('正在退出房间…') end)
    pcall(function() hintLine:setText('正在离开房间，请稍候…') end)
  end

  startBtn = roomButton('lanroom_start', '开 始 游 戏', 630, 282, 430, 102, function()
    local start = rawget(_G, 'ProjectWZMLanStart')
    if type(start) ~= 'function' then
      hintLine:setText('缺少开始接口，无法开局')
      return
    end
    local ms = rawget(_G, 'ProjectWZMMatchStart')
    if type(ms) == 'table' and ms.phase and ms.phase ~= 'idle' then return end
    local tm = LUI.FlowManager.GetStackTop(LUI.FlowManager.GetFlowManager(LUI.primaryRoot))
    local target = (tm and tm.menu) or menu
    local ok, res = pcall(start, target)
    if not ok then
      rawset(_G, 'ProjectWZMPageError', 'lanroom:start:' .. tostring(res))
      hintLine:setText('开始失败：' .. tostring(res):sub(1, 46))
      return
    end
    if res == false then
      hintLine:setText('开局参数无效，请返回大厅更改设置')
      return
    end
    -- 开局状态机走起后，下一拍 Lab.lanRoomTick 看到 phase~='idle' 会摘掉这层 overlay。
  end, 32, true)
  leaveBtn = roomButton('lanroom_leave', '退出房间', -720, 290, 300, 86, leaveRoom, 24, false)
  gearBtn = roomButton('lanroom_gear', '配 装', -1040, 290, 300, 86, openGear, 24, false)
  waitLbl = mkLabel(menu, '等待房主开始游戏…', 560, 302, 500, 62, 28, C_ON, LUI.Alignment.Center)
  setVisible(startBtn, false)
  setVisible(waitLbl, false)

  refresh()
  menu.__labRoomRefresh = refresh
  return menu
end
