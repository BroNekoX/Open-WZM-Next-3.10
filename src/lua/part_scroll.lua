-- ============================================================================
-- part_scroll.lua — touch-drag row scrolling for our own Lua pages.
-- Ported from otherwzm GFX:537-610 (tsUnits/tsInstall): the engine delivers touches to
-- LUI.UIRoot.ProcessTouchEvent; a drag beyond 32 design units cancels the touched button and
-- feeds incremental row deltas to the active viewport. Short touches stay ordinary taps.
-- ============================================================================
M._scrollAreas = M._scrollAreas or {}
M._scrollBase = M._scrollBase or setmetatable({}, { __mode = 'k' })
function M.markScrollable(e, x, y, w, h)
  if e then M._scrollBase[e] = { x = x, y = y, w = w, h = h } end
  return e
end

local function scrollUnits(x, y)
  local ok, x1, y1, x2, y2 = pcall(function() return LUI.primaryRoot:getRect() end)
  if not ok or type(x2) ~= 'number' or type(y2) ~= 'number' or y2 <= y1 then return nil end
  local sc = (y2 - y1) / 1080
  if sc <= 0 then return nil end
  local k = sc * (tonumber(UIK) or 1)
  return (x - (x1 + x2) / 2) / k, (y - (y1 + y2) / 2) / k
end

local function scrollInstall()
  local RT = rawget(_G, 'LUI') and LUI.UIRoot
  if type(RT) ~= 'table' or rawget(RT, '__labScrollInstalled') then return end
  local orig = RT.ProcessTouchEvent
  if type(orig) ~= 'function' then return end
  rawset(RT, '__labScrollInstalled', true)
  local THR = 32
  RT.ProcessTouchEvent = function(root, ev, ...)
    if type(ev) ~= 'table' then return orig(root, ev, ...) end
    local nm = ev.name
    local T = M._scrollTouch
    if nm == 'touchbegin' then
      T = nil
      local ux, uy = scrollUnits(tonumber(ev.x) or 0, tonumber(ev.y) or 0)
      if ux then
        local hit = nil
        local areas = M._scrollAreas
        for i = #areas, 1, -1 do
          local a = areas[i]
          if ux >= a.x and ux <= a.x + a.w and uy >= a.y and uy <= a.y + a.h then hit = a break end
        end
        if hit then T = { id = ev.id or 0, x = ux, y = uy, applied = 0, area = hit } end
      end
      M._scrollTouch = T
    elseif T and ev.id == T.id and (nm == 'touchmove' or nm == 'touchend') then
      local ux, uy = scrollUnits(tonumber(ev.x) or 0, tonumber(ev.y) or 0)
      if ux and not T.drag and math.abs(ux - T.x) + math.abs(uy - T.y) > THR then
        T.drag = true
        local c = {}
        for k, v in pairs(ev) do c[k] = v end
        c.name = 'touchend'; c.x = -100000; c.y = -100000
        pcall(orig, root, c, ...)
      end
      if T.drag then
        local a = T.area
        if a and ux then
          local d = T.y - uy
          local n = d >= 0 and math.floor(d / a.step + 0.35) or -math.floor(-d / a.step + 0.35)
          if n ~= T.applied then
            local dd = n - T.applied
            T.applied = n
            pcall(a.fn, dd)
          end
        end
        if nm == 'touchend' then M._scrollTouch = nil end
        return true
      end
      if nm == 'touchend' then M._scrollTouch = nil end
    end
    return orig(root, ev, ...)
  end
end

function M.registerScroll(owner, x, y, w, h, step, fn)
  scrollInstall()
  local areas = M._scrollAreas
  for i = #areas, 1, -1 do if areas[i].owner == owner then table.remove(areas, i) end end
  areas[#areas + 1] = { owner = owner, x = x, y = y + YOFF, w = w, h = h, step = step, fn = fn }
end

function M.unregisterScroll(owner)
  local areas = M._scrollAreas
  for i = #areas, 1, -1 do if areas[i].owner == owner then table.remove(areas, i) end end
  if M._scrollTouch and M._scrollTouch.area and M._scrollTouch.area.owner == owner then M._scrollTouch = nil end
end

-- Reposition one created control from its original design-coordinate box. Hidden rows are moved far below
-- the viewport as well as hidden, so an invisible button cannot remain in the hit-test path.
function M.setScrollShift(e, dy, visible)
  local b = e and M._scrollBase[e]
  if not b then return end
  local off = dy + YOFF
  pcall(e.SetAnchorsAndPosition, e, 0.5, 0.5, 0.5, 0.5, px(b.x), px(b.x + b.w), px(b.y + off), px(b.y + b.h + off))
  if visible then pcall(e.SetAlpha, e, 1) else pcall(e.SetAlpha, e, 0) end
  if e.SetVisible then pcall(e.SetVisible, e, visible and true or false) end
end
