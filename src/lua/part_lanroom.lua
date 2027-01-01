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
-- out 只在 refresh 内部传：复位同一张缓冲里的条目表，避免每拍重建玩家行表；
-- 不传 out 的公开调用仍返回一张全新的表（条目也是新的），与旧语义一致。
-- 房间页每秒 refresh 一次；DataSource 对象与路径串缓存复用，去掉每拍 5×N 个
-- ds.new() + pcall 闭包（reverse/engine/deep2/cpu-perf-deep.md §3.3：泵内 Lua 调用贵）。
-- 缓存按 ds 表身份失效；某个 GetValue 抛错只清这一条，下一拍重建，与原来逐项 pcall 同义。
-- 整个页面是同一个 chunk，不能再加 chunk 级 local（Lua 5.1 上限 200），缓存挂在模块表 M。
M._lanRoomRosterCache = { ds = {}, empty = {} }
local function partLanRoomRoster(lab, out)
  local list = out or {}
  local rc = M._lanRoomRosterCache
  local count = 0
  local n = 0
  if type(Lobby) == 'table' and type(Lobby.GetCurrentNumLobbyMembers) == 'function' then
    local ok, v = pcall(Lobby.GetCurrentNumLobbyMembers, 0)
    if ok then n = tonumber(v) or 0 end
  end
  local ds = type(LUI) == 'table' and LUI.DataSourceInGlobalModel or nil
  if type(ds) == 'table' and type(ds.new) == 'function' then
    local paths = rc.paths
    local getv = rc.get
    local cache = rc.ds
    if rc.dsOwner ~= ds then
      rc.dsOwner = ds
      for k in pairs(cache) do cache[k] = nil end
    end
    local meName = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
    for i = 0, math.min(n, 18) - 1 do
      local p = paths[i]
      local xuid = tonumber(getv(ds, cache, p[3]))
      if not (xuid and xuid < 4294967296) then
        local name = tostring(getv(ds, cache, p[1]) or ''):gsub('%(.*$', '')
        if name ~= '' and not name:find('xhash', 1, true) and name:sub(1, 1) ~= '@' then
          local idx = tonumber(getv(ds, cache, p[2]))
          local mine = getv(ds, cache, p[4])
          local team = tonumber(getv(ds, cache, p[5]))
          local isMe = (mine == true) or (meName ~= '' and name == meName)
          local isHost = (idx == 0)
          count = count + 1
          local it = list[count]
          if it then
            it.name, it.host, it.me = name, isHost, isMe
            it.idx, it.xuid, it.team = idx, xuid, team
          else
            list[count] = { name = name, host = isHost, me = isMe,
                            idx = idx, xuid = xuid, team = team }
          end
        end
      end
    end
  end
  if count == 0 then
    local nm = tostring(rawget(_G, 'ProjectWZMLabPlayerName') or '')
    if nm == '' and type(Lobby) == 'table' and type(Lobby.GetLobbyHostGamertag) == 'function' then
      local ok, v = pcall(Lobby.GetLobbyHostGamertag, 0)
      if ok then nm = tostring(v or '') end
    end
    if nm:find('xhash', 1, true) or nm:sub(1, 1) == '@' then nm = '' end
    if nm == '' then nm = '你' end
    local st = rawget(_G, 'ProjectWZMLanState')
    local host = rawget(_G, 'ProjectWZMLanHosting') == true or
                 (type(st) == 'table' and (st.hosting == true or st.hosting == 1))
    local team = tonumber(lab and lab.side)
    count = 1
    local it = list[1]
    if it then
      it.name, it.host, it.me = nm, host, true
      it.idx, it.xuid, it.team = 0, nil, team
    else
      list[1] = { name = nm, host = host, me = true, idx = 0, team = team }
    end
  end
  for i = count + 1, #list do list[i] = nil end
  table.sort(list, rc.less)
  return list
end

M._lanRoomRosterCache.value = function(dsObj) return dsObj:GetValue(0) end

M._lanRoomRosterCache.get = function(ds, cache, path)
  local d = cache[path]
  if d == nil then
    local ok, v = pcall(ds.new, path)
    if not ok or v == nil then return nil end
    d = v
    cache[path] = d
  end
  local ok, v = pcall(M._lanRoomRosterCache.value, d)
  if not ok then
    cache[path] = nil
    return nil
  end
  return v
end

M._lanRoomRosterCache.less = function(a, b)
  if a.host ~= b.host then return a.host == true end
  return (tonumber(a.idx) or 999) < (tonumber(b.idx) or 999)
end

M._lanRoomRosterCache.init = function()
  local paths = {}
  for i = 0, 17 do
    local p = 'alwaysLoaded.activeParty.members.' .. i .. '.'
    paths[i] = { p .. 'gamertag', p .. 'memberIndex', p .. 'xuid',
                 p .. 'isMyPlayer', p .. 'team' }
  end
  M._lanRoomRosterCache.paths = paths
end
M._lanRoomRosterCache.init()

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
  local sideButtons = {}
  local sideAskWant, sideAskKey, sideAskN = nil, nil, 0
  local rosterBuf, teamSigBuf, sigParts = {}, {}, {}
  local rowCache, rowShown, sideShown = {}, {}, {}
  local startShown, waitShown, leaveShown = false, false, nil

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
    rowShown[i] = false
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
    return e, t, fill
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

  -- 房主/guest 都从当前 MainMenu 上找原生入口（配装 tab3 / 游戏设置 SettingsButton）。
  local function mainMenuNow()
    local fm = LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
    for _, mi in ipairs(fm.menuInfoStack or {}) do
      if mi.name == 'MainMenuMobile' and mi.menu then return mi.menu end
    end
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
      return root
    end
  end

  local function pressMainWidget(whereId, widgetId)
    local mainMenu = mainMenuNow()
    local nav = mainMenu and (whereId and findDeep(mainMenu, whereId, 0) or mainMenu)
    local w = nav and findDeep(nav, widgetId, 0)
    if not w then
      rawset(_G, 'ProjectWZMPageError', 'lanroom:widget-missing:' .. widgetId)
      pcall(function() hintLine:setText('未找到原生入口（' .. widgetId .. '），请返回大厅后重试') end)
      return false
    end
    local ok = pcall(function() w:processEvent({ name = 'button_action', controller = 0, target = w }) end)
    if not ok then rawset(_G, 'ProjectWZMPageError', 'lanroom:press-failed:' .. widgetId) end
    return ok
  end

  local function openGear() return pressMainWidget('tabNavigator', 'tab3') end
  -- 与 PC hub 的「游戏设置」同一个原生 SettingsButton；退出设置后 MainMenu 与这层 overlay 都还在。
  local function openSettings() return pressMainWidget(nil, 'SettingsButton') end

  local function sideTeamTick(list, roleName, n)
    if roleName ~= 'guest' then
      sideAskWant, sideAskKey, sideAskN = nil, nil, 0
      return
    end
    local cur
    for i = 1, #list do if list[i].me then cur = tonumber(list[i].team) break end end
    local want = (tonumber(lab.side) == 1) and 1 or 2
    local key = n * 8 + want * 2 + (lab.sideRandom and 1 or 0)
    if sideAskWant ~= want or sideAskKey ~= key then
      sideAskWant, sideAskKey, sideAskN = want, key, 0
    end
    if cur == want then sideAskN = 0 return end
    if (sideAskN or 0) >= 5 then return end
    -- otherwzm sideTeamTick: guest 通过游戏自己的 party_requestTeam 向 host 请求所在队；
    -- pinHostTeam 已封装 Engine console 调用（boot_page.lua），这里不再猜别的入口。
    local pin = rawget(_G, '__labPinHostTeam')
    if type(pin) == 'function' then
      sideAskN = (sideAskN or 0) + 1
      pcall(pin, want)
    end
  end

  local leaveRoom
  local function refresh()
    local st = rawget(_G, 'ProjectWZMLanState')
    if type(st) ~= 'table' then st = M._lanRoomRosterCache.empty end
    local list = partLanRoomRoster(lab, rosterBuf)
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
    local joining = roleName == 'solo' and (st.joinBusy or lab.lanRoomJoinAt ~= nil)
    role = joining and 'joining' or roleName
    if not lab.lanRoomDismissed then leaving = false end
    -- 预建的隐藏 UI 也会调用 refresh；只有已显示的房间能消费本次取消回执。
    if menu.__labRoomRefresh and lab.lanExitPending and lab.lanJoinSeq == st.joinAck and
        role == 'guest' and tonumber(st.lanGuest) == 1 and tonumber(st.partyActive) == 1 and tonumber(st.partyHost) == 0 then
      leaveRoom()
      return
    end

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
      hintTxt = '其他玩家在「加入房间」搜索或输入本机 IP。多人或大逃杀选好后，人齐点「开始游戏」；加入者不要改房主的地图/难度。'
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
    local sideText = lab.sideRandom and ('随机（本次 ' .. side .. '）') or side
    sideTeamTick(list, roleName, n)
    local hostWho = hostName
    local addr = tostring(st.ip or '--') .. ':' .. tostring(st.port or 26016)
      .. '  ·  ' .. tostring(st.kind or '--')
    local teamSig = teamSigBuf
    for i = 1, n do teamSig[i] = tostring(list[i].team or '') end
    local sp = sigParts
    sp[1], sp[2], sp[3] = role, tostring(n), hostName
    sp[4], sp[5], sp[6] = mapTxt, modeTxt, botsTxt
    sp[7], sp[8], sp[9] = sideText, hostWho, addr
    sp[10], sp[11], sp[12] = stateTxt, hintTxt, table.concat(teamSig, ',', 1, n)
    sp[13] = tostring(lab.sideRandom and 1 or 0)
    local sig = table.concat(sp, '|', 1, 13)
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
    peopleLine:setText('你的阵营：' .. sideText .. '  ·  玩家 ' .. n .. ' / 12')
    addrLine:setText('本机：' .. addr)
    stateLine:setText(stateTxt)
    hintLine:setText(hintTxt)
    countLabel:setText(n .. ' 名玩家')
    local showStart = (role == 'host') and not leaving
    if startShown ~= showStart then
      startShown = showStart
      setVisible(startBtn, showStart)
    end
    local showWait = role ~= 'host'
    if waitShown ~= showWait then
      waitShown = showWait
      setVisible(waitLbl, showWait)
    end
    waitLbl:setText(lab.lanExitPending and '正在取消加入…' or role == 'guest' and '等待房主开始游戏…' or
      (role == 'joining' and '正在加入房间…' or '未在房间中'))
    if leaveShown ~= true then
      leaveShown = true
      setVisible(leaveBtn, true)
    end
    for i = 1, #sideButtons do
      local b = sideButtons[i]
      local on = (b.random and lab.sideRandom) or
                 ((not lab.sideRandom) and b.side == ((tonumber(lab.side) == 1) and 1 or 2))
      if sideShown[i] ~= on then
        sideShown[i] = on
        b.fill:SetRGBFromInt(on and C_ON or C_OFF)
        b.text:SetRGBFromInt(on and C_TXT_ON or C_TXT)
      end
    end

    for i = 1, 12 do
      local pl = list[i]
      if pl then
        local rc = rowCache[i]
        if not rc then rc = {} rowCache[i] = rc end
        if rc.name ~= pl.name then
          rc.name = pl.name
          rowName[i]:setText(pl.name)
        end
        local tt = (pl.team == 1) and '战术核心' or ((pl.team == 2) and '特别小组' or '未分队')
        if rc.teamTxt ~= tt then
          rc.teamTxt = tt
          rowTeam[i]:setText(tt)
        end
        local tc = (pl.team == 1) and 0xc98b45 or ((pl.team == 2) and 0x73aee0 or C_DIM)
        if rc.teamCol ~= tc then
          rc.teamCol = tc
          rowTeam[i]:SetRGBFromInt(tc)
        end
        local tag
        if pl.host then
          tag = pl.me and '房主 · 你' or '房主'
        else
          tag = pl.me and '你' or ''
        end
        if rc.tag ~= tag then
          rc.tag = tag
          rowTag[i]:setText(tag)
        end
        local tgc = pl.host and C_ON or C_DIM
        if rc.tagCol ~= tgc then
          rc.tagCol = tgc
          rowTag[i]:SetRGBFromInt(tgc)
        end
        if rowShown[i] ~= true then
          rowShown[i] = true
          setVisible(rowBoxes[i], true)
        end
      elseif rowShown[i] ~= false then
        rowShown[i] = false
        setVisible(rowBoxes[i], false)
      end
    end
  end

  local function applySideChoice(pick)
    if pick == 'random' then
      math.randomseed(os.time() + math.floor((os.clock() % 1) * 1000000))
      lab.side = (math.random(1, 2) == 1) and 1 or 2
      lab.sideRandom = true
    else
      lab.side = (tonumber(pick) == 1) and 1 or 2
      lab.sideRandom = false
    end
    if type(lab.rendererOptions) == 'table' then
      lab.rendererOptions.team_side = lab.sideRandom and 0 or lab.side
    end
    lab.pendingSettings = true
    rawset(_G, 'ProjectWZMHostTeam', lab.side)
    rawset(_G, '__labSideKeepSent', nil)
    sideAskWant, sideAskKey, sideAskN = nil, nil, 0
    menu.__labRoomSig = nil
    refresh()
  end

  leaveRoom = function()
    if leaving then return end
    if role == 'joining' then
      -- 未提交的搜索可立即取消；已提交则等真实 guest 形成后走同一个退出入口。
      if lab.lanExitPending then return end
      lab.lanExitPending = true
      lab.lanCmdSeq = (tonumber(lab.lanCmdSeq) or 0) + 1
      lab.lanJoinSeq = lab.lanCmdSeq
      rawset(_G, 'ProjectWZMLanCmd', tostring(lab.lanCmdSeq) .. '|cancel|')
      waitLbl:setText('正在取消加入…')
      return
    end
    lab.lanExitPending = nil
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
    startShown = false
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

  -- 右上角：与 PC hub「游戏设置」同一个原生 SettingsButton；退出后 MainMenu 和这层 overlay 都还在。
  roomButton('lanroom_settings', '游戏设置', 830, -443, 200, 58, openSettings, 20, false)

  -- 页面底部：你的阵营（PC UI 同款选项）＋ 随机。三态高亮由 refresh 画。
  mkLabel(menu, '你的阵营', -420, 318, 150, 44, 22, C_DIM, LUI.Alignment.Left)
  local sideOpts = { { 'random', '随 机' }, { 2, '特别小组' }, { 1, '战术核心' } }
  for i, opt in ipairs(sideOpts) do
    local choice = opt[1]
    local b, t, fill = roomButton('lanroom_side_' .. tostring(choice), opt[2],
      -255 + (i - 1) * 230, 306, 220, 84, function() applySideChoice(choice) end, 20, false)
    sideButtons[#sideButtons + 1] = { fill = fill, text = t, random = (choice == 'random'), side = choice }
  end

  refresh()
  menu.__labRoomRefresh = refresh
  return menu
end
